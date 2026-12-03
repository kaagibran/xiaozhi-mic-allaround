import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bloc/bloc.dart';
import 'package:meta/meta.dart';
import 'package:opus_dart/opus_dart.dart';
import 'package:opus_flutter/opus_flutter.dart' as opus_flutter;
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:taudio/public/fs/flutter_sound.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:xiaozhi/bloc/chat/mcp_handler.dart';
import 'package:xiaozhi/common/x_const.dart';
import 'package:xiaozhi/model/storage_message.dart';
import 'package:xiaozhi/model/websocket_message.dart';
import 'package:xiaozhi/util/common_utils.dart';
import 'package:xiaozhi/util/shared_preferences_util.dart';
import 'package:xiaozhi/util/storage_util.dart';

part 'chat_event.dart';
part 'chat_state.dart';

class ChatBloc extends Bloc<ChatEvent, ChatState> {
  WebSocketChannel? _websocketChannel;

  StreamSubscription? _websocketStreamSubscription;

  AudioRecorder? _audioRecorder;

  FlutterSoundPlayer? _audioPlayer;

  Stream<Uint8List>? _audioRecorderStream;

  StreamSubscription<Uint8List>? _audioRecorderSubscription;

  String? _sessionId;

  int _audioSampleRate = AudioParams.sampleRate16000;

  int _audioChannels = AudioParams.channels1;

  int _audioFrameDuration = AudioParams.frameDuration60;

  final int _messageListPaginatedLimit = 20;

  int _messageListPaginatedOffset = 0;

  bool _isOnCall = false;

  // Report a speaker/player failure in the chat only once, so a broken
  // player is visible instead of failing silently.
  bool _audioPlayerErrorReported = false;

  final McpHandler _mcpHandler = McpHandler();

  @override
  Future<void> close() {
    if (null != _websocketStreamSubscription) {
      _websocketStreamSubscription!.cancel();
      _websocketStreamSubscription = null;
    }
    if (null != _audioRecorderSubscription) {
      _audioRecorderSubscription!.cancel();
      _audioRecorderSubscription = null;
    }
    return super.close();
  }

  void _initWebsocketListener() {
    _websocketStreamSubscription = _websocketChannel!.stream.listen(
      (data) async {
        try {
          if (data is String) {
            final Map<String, dynamic> json = jsonDecode(data);
            // MCP tool calls arrive on the same socket; handle them
            // before the normal chat-message parsing.
            if (json['type'] == 'mcp') {
              await _onMcp(json);
              return;
            }
            final WebsocketMessage message = WebsocketMessage.fromJson(json);

            if (null != message.sessionId) {
              _sessionId = message.sessionId;
            }
            if (null != message.audioParams) {
              _audioSampleRate = message.audioParams!.sampleRate;
              _audioChannels = message.audioParams!.channels;
              _audioFrameDuration = message.audioParams!.frameDuration;
            }

            if (message.type == WebsocketMessage.typeSpeechToText) {
              if (null != _audioRecorder &&
                  await _audioRecorder!.isRecording()) {
                await _audioRecorder!.stop();
              }

              if (null != message.text) {
                add(
                  ChatOnMessageEvent(
                    message: StorageMessage(
                      id: Uuid().v4(),
                      text: message.text!,
                      sendByMe: true,
                      createdAt: DateTime.now(),
                    ),
                  ),
                );
              }
            } else if (message.type == WebsocketMessage.typeTextToSpeech &&
                message.state == WebsocketMessage.stateSentenceStart &&
                null != message.text) {
              add(
                ChatOnMessageEvent(
                  message: StorageMessage(
                    id: Uuid().v4(),
                    text: message.text!,
                    sendByMe: false,
                    createdAt: DateTime.now(),
                  ),
                ),
              );
            } else if (message.type == WebsocketMessage.typeTextToSpeech &&
                message.state == WebsocketMessage.stateStop &&
                _isOnCall) {
              add(ChatStartListenEvent());
            }
          } else if (data is List<int>) {
            // Binary Opus frames from the server. Accept plain List<int>
            // too: on some runtimes the frames do not arrive as
            // Uint8List, and the old `is Uint8List` check silently
            // dropped every audio frame (replies showed as text, but
            // no voice ever played).
            final Uint8List opusBytes =
                data is Uint8List ? data : Uint8List.fromList(data);
            final Uint8List? pcmBytes = await CommonUtils.opusToPcm(
              opusData: opusBytes,
              sampleRate: _audioSampleRate,
              channels: _audioChannels,
            );
            if (null != pcmBytes) {
              try {
                if (false == _audioPlayer!.isOpen()) {
                  await _audioPlayer!.openPlayer();
                }

                if (_audioPlayer!.isPlaying) {
                  _audioPlayer!.uint8ListSink!.add(pcmBytes);
                } else {
                  try {
                    await _startTtsPlayer();
                  } catch (_) {
                    // A failed start can leave the native player
                    // half-initialized ("Player is already initialized"
                    // on the next try) — reset it and try once more.
                    try {
                      await _audioPlayer!.stopPlayer();
                    } catch (_) {}
                    await _startTtsPlayer();
                  }
                  // Feed the first frame too — the old code dropped it.
                  _audioPlayer!.uint8ListSink!.add(pcmBytes);
                }
              } catch (e) {
                if (!_audioPlayerErrorReported) {
                  _audioPlayerErrorReported = true;
                  add(
                    ChatOnMessageEvent(
                      message: StorageMessage(
                        id: Uuid().v4(),
                        text: 'Speaker error: $e',
                        sendByMe: false,
                        createdAt: DateTime.now(),
                      ),
                    ),
                  );
                }
              }
            }
          }
        } catch (e, s) {
          print('___ERROR Listen $s $e');
        }
      },
      onError: (e) {
        print('___ERROR Websocket $e');
      },
      onDone: () {
        print('___INFO Websocket Closed');
        if (null != _websocketStreamSubscription) {
          _websocketStreamSubscription!.cancel();
          _websocketStreamSubscription = null;
        }
      },
    );
  }

  Future<void> _startTtsPlayer() async {
    await _audioPlayer!.startPlayerFromStream(
      codec: Codec.pcm16,
      interleaved: false,
      numChannels: _audioChannels,
      sampleRate: _audioSampleRate,
      // 1024 was below the documented default (8192) and can make
      // AudioTrack creation fail on some devices ("startPlayer() error").
      bufferSize: 8192,
    );
  }

  Future<void> _onMcp(Map<String, dynamic> json) async {
    final Map<String, dynamic>? response = await _mcpHandler.handle(
      json,
      sessionId: _sessionId,
    );
    if (null != response && null != _websocketChannel) {
      _websocketChannel!.sink.add(jsonEncode(response));
    }
  }

  Future<void> _connectWebsocket() async {
    _websocketChannel = IOWebSocketChannel.connect(
      Uri.parse(
        (await SharedPreferencesUtil().getWebsocketUrl()) ??
            XConst.defaultWebsocketUrl,
      ),
      headers: {
        "Protocol-Version": "1",
        "Device-Id": await SharedPreferencesUtil().getMacAddress(),
      },
    );

    _initWebsocketListener();

    _websocketChannel!.sink.add(
      jsonEncode(
        WebsocketMessage(
          type: WebsocketMessage.typeHello,
          transport: WebsocketMessage.transportWebSocket,
          audioParams: AudioParams(
            sampleRate: _audioSampleRate,
            channels: _audioChannels,
            frameDuration: _audioFrameDuration,
            format: AudioParams.formatOpus,
          ),
        ).toJson(),
      ),
    );
  }

  ChatBloc() : super(ChatInitialState()) {
    on<ChatEvent>((event, emit) async {
      if (event is ChatInitialEvent) {
        try {
          await _connectWebsocket();

          _audioRecorder = AudioRecorder();

          _audioPlayer = FlutterSoundPlayer();

          initOpus(await opus_flutter.load());

          List<StorageMessage> messageList = await StorageUtil()
              .getPaginatedMessages(
                limit: _messageListPaginatedLimit,
                offset: _messageListPaginatedOffset,
              );

          emit(ChatInitialState(messageList: messageList));
        } catch (e, s) {
          print('___ERROR ChatInitialEvent $e $s');
        }
      }

      if (event is ChatStartListenEvent) {
        if (!await Permission.microphone.isGranted) {
          if (!event.isRequestMicrophonePermission ||
              !await Permission.microphone.request().isGranted) {
            emit(ChatNoMicrophonePermissionState());
          }
          if (!_isOnCall) {
            return;
          }
        }

        // CAMCORDER audio source (top mic) needs CAMERA permission at
        // runtime on Android — without it the recorder fails to start
        // and hold-to-talk silently does nothing.
        if (!await Permission.camera.isGranted) {
          await Permission.camera.request();
        }

        if (null == _websocketStreamSubscription) {
          _initWebsocketListener();
        }

        _websocketChannel!.sink.add(
          jsonEncode(
            WebsocketMessage(
              type: WebsocketMessage.typeListen,
              sessionId: _sessionId,
              state: WebsocketMessage.stateStart,
              mode: WebsocketMessage.modeAuto,
            ).toJson(),
          ),
        );

        _audioRecorderStream = (await _audioRecorder!.startStream(
          RecordConfig(
            encoder: AudioEncoder.pcm16bits,
            // CAMCORDER source uses the top mic (same as video recording),
            // the bottom mic on this device is broken.
            androidConfig: const AndroidRecordConfig(
              audioSource: AndroidAudioSource.camcorder,
            ),
            echoCancel: true,
            // Noise suppression muffles the top (secondary) mic —
            // leave it off so speech stays clearer.
            noiseSuppress: false,
            numChannels: _audioChannels,
            sampleRate: _audioSampleRate,
          ),
        ));

        if (null != _audioRecorderSubscription) {
          _audioRecorderSubscription!.cancel();
          _audioRecorderSubscription = null;
        }

        _audioRecorderSubscription = _audioRecorderStream!.listen((data) async {
          if (_websocketChannel != null &&
              data.isNotEmpty &&
              data.length % 2 == 0) {
            Uint8List? opusData = await CommonUtils.pcmToOpus(
              pcmData: data,
              sampleRate: _audioSampleRate,
              frameDuration: _audioFrameDuration,
            );
            if (null != opusData) {
              _websocketChannel!.sink.add(opusData);
            }
          }
        });
      }

      if (event is ChatOnMessageEvent) {
        await StorageUtil().insertMessage(event.message);
        emit(
          ChatInitialState(messageList: [event.message, ...state.messageList]),
        );
      }

      if (event is ChatLoadMoreEvent) {
        _messageListPaginatedOffset += _messageListPaginatedLimit;
        List<StorageMessage> messageList = await StorageUtil()
            .getPaginatedMessages(
              limit: 20,
              offset: _messageListPaginatedOffset,
            );
        emit(
          ChatInitialState(
            messageList: [...state.messageList, ...messageList],
            hasMore: messageList.length == _messageListPaginatedLimit,
          ),
        );
      }

      if (event is ChatStopListenEvent) {
        if (null != _audioRecorder && (await _audioRecorder!.isRecording())) {
          await _audioRecorder!.stop();
        }
      }

      if (event is ChatSendTextEvent) {
        // Echo the typed message in the chat list, same as an STT result.
        add(
          ChatOnMessageEvent(
            message: StorageMessage(
              id: Uuid().v4(),
              text: event.text,
              sendByMe: true,
              createdAt: DateTime.now(),
            ),
          ),
        );

        // Typing must work with a broken mic: no microphone permission here.
        if (null == _websocketChannel) {
          await _connectWebsocket();
        }

        if (null == _websocketStreamSubscription) {
          _initWebsocketListener();
        }

        try {
          _websocketChannel!.sink.add(
            jsonEncode(
              WebsocketMessage(
                type: WebsocketMessage.typeListen,
                sessionId: _sessionId,
                state: WebsocketMessage.stateDetect,
                text: event.text,
              ).toJson(),
            ),
          );
        } catch (_) {
          // Socket died since startup: reconnect once and resend.
          await _connectWebsocket();
          _websocketChannel!.sink.add(
            jsonEncode(
              WebsocketMessage(
                type: WebsocketMessage.typeListen,
                sessionId: _sessionId,
                state: WebsocketMessage.stateDetect,
                text: event.text,
              ).toJson(),
            ),
          );
        }
      }

      if (event is ChatStartCallEvent) {
        _isOnCall = true;
        add(ChatStartListenEvent());
      }

      if (event is ChatStopCallEvent) {
        _isOnCall = false;
        add(ChatStopListenEvent());
      }
    });
  }
}
