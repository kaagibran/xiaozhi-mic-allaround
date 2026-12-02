import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:xiaozhi/util/shared_preferences_util.dart';

/// MCP (Model Context Protocol) handler for XiaoZhi.
///
/// Tool calls from the server arrive over the same WebSocket as the voice
/// chat, as JSON with type "mcp" and a JSON-RPC 2.0 payload. This device
/// acts as the MCP server; the xiaozhi server is the MCP client.
/// Mirrors PiSugar/whisplay-xiaozhi (protocol/mcp_handler.py).
class McpHandler {
  static const String _cameraToolName = 'self.camera.take_photo';

  String? _visionUrl;

  String? _visionToken;

  /// Handles one incoming MCP message (top-level WebSocket JSON).
  /// Returns the response envelope to send back, or null when no reply
  /// is needed (e.g. notifications or messages without an id).
  Future<Map<String, dynamic>?> handle(
    Map<String, dynamic> message, {
    String? sessionId,
  }) async {
    final Map<String, dynamic> payload =
        (message['payload'] as Map<String, dynamic>?) ?? {};
    final dynamic rpcId = payload['id'];
    final String method = (payload['method'] as String?) ?? '';
    final Map<String, dynamic> params =
        (payload['params'] as Map<String, dynamic>?) ?? {};

    if (null == rpcId) {
      return null;
    }

    late final Map<String, dynamic> result;

    if (method == 'initialize') {
      // The server offers the vision endpoint here (if vision is enabled
      // for this agent in the console). Store it for the camera tool.
      final Map<String, dynamic> capabilities =
          (params['capabilities'] as Map<String, dynamic>?) ?? {};
      final Map<String, dynamic> vision =
          (capabilities['vision'] as Map<String, dynamic>?) ?? {};
      _visionUrl = vision['url'] as String?;
      _visionToken = vision['token'] as String?;

      result = {
        'protocolVersion': params['protocolVersion'] ?? '2024-11-05',
        'capabilities': {
          'tools': {'listChanged': true},
        },
        'serverInfo': {'name': 'xiaozhi-android', 'version': '1.0.0+4'},
      };
    } else if (method == 'tools/list') {
      result = {
        'tools': [
          {
            'name': _cameraToolName,
            'description':
                'Take a photo with the phone camera and ask the vision model about it. '
                'Use this tool when the user asks what the camera sees or what is in front of them.',
            'inputSchema': {
              'type': 'object',
              'properties': {
                'question': {
                  'type': 'string',
                  'description':
                      'The question to ask the vision model about the photo.',
                },
              },
              'required': ['question'],
            },
          },
        ],
      };
    } else {
      // tools/call (or anything else): tool name comes from params.
      result = await _callTool(params, method);
    }

    return {
      'session_id': sessionId,
      'type': 'mcp',
      'payload': {'jsonrpc': '2.0', 'id': rpcId, 'result': result},
    };
  }

  Future<Map<String, dynamic>> _callTool(
    Map<String, dynamic> params, [
    String method = '',
  ]) async {
    final String toolName = (params['name'] as String?) ?? method;

    Map<String, dynamic> arguments = {};
    final dynamic rawArguments = params['arguments'];
    if (rawArguments is Map<String, dynamic>) {
      arguments = rawArguments;
    } else if (rawArguments is String) {
      try {
        arguments = jsonDecode(rawArguments) as Map<String, dynamic>;
      } catch (_) {}
    }

    if (toolName != _cameraToolName) {
      return {'error': 'Unknown tool: $toolName'};
    }

    try {
      final String text = await _takePhotoAndExplain(arguments);
      return {
        'content': [
          {'type': 'text', 'text': text},
        ],
      };
    } catch (e) {
      return {'error': e.toString()};
    }
  }

  Future<String> _takePhotoAndExplain(
    Map<String, dynamic> arguments,
  ) async {
    final String question = ((arguments['question'] as String?) ?? '').trim();
    if (question.isEmpty) {
      throw ArgumentError('question is required');
    }
    if (null == _visionUrl ||
        _visionUrl!.isEmpty ||
        null == _visionToken ||
        _visionToken!.isEmpty) {
      throw StateError('Image explain URL or token is not set');
    }

    if (!await Permission.camera.isGranted) {
      if (!await Permission.camera.request().isGranted) {
        throw StateError('Camera permission denied');
      }
    }

    final XFile? photo = await ImagePicker().pickImage(
      source: ImageSource.camera,
    );
    if (null == photo) {
      throw StateError('Photo capture cancelled');
    }

    final Uint8List bytes = await photo.readAsBytes();

    final Dio dio = Dio();
    final FormData formData = FormData.fromMap({
      'question': question,
      'file': MultipartFile.fromBytes(
        bytes,
        filename: 'camera.jpg',
        contentType: DioMediaType('image', 'jpeg'),
      ),
    });
    final Response<String> response = await dio.post<String>(
      _visionUrl!,
      data: formData,
      options: Options(
        headers: {
          'Authorization': 'Bearer $_visionToken',
          'Device-Id': await SharedPreferencesUtil().getMacAddress(),
        },
        responseType: ResponseType.plain,
      ),
    );
    return response.data ?? '';
  }
}
