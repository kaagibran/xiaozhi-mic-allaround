# Xiaozhi Mic Allround

A modified build of the [liu731/xiaozhi](https://github.com/liu731/xiaozhi)
Flutter client (v1.0.0+3) for the [Xiaozhi](https://xiaozhi.me) voice assistant,
with four changes on top of the upstream app:

1. **Camcorder audio source** — voice input records with Android's `CAMCORDER`
   audio source (the top microphone on many phones) instead of the default
   `MIC` source. Useful when the primary microphone is unavailable.
2. **xiaozhi.me as the default server** — the default OTA and WebSocket URLs
   point at the official xiaozhi.me cloud
   (`https://api.tenclass.net/xiaozhi/ota/`,
   `wss://api.tenclass.net/xiaozhi/v1/`) instead of the fork author's tunnel
   server.
3. **Text input** — a message field with a send button sits above the
   hold-to-talk button, so you can chat by typing. Text is sent as a `listen`
   message with `state: detect`.
4. **Camera / vision (MCP)** — the app advertises the `self.camera.take_photo`
   MCP tool. When the assistant asks to see something, the system camera
   opens; the photo is uploaded to the vision endpoint the server provides,
   and the assistant answers from it. No camera toggle is needed in the
   xiaozhi.me console: the tool is registered by the app itself, and the
   server does the image analysis.

The app label is "Xiaozhi (mic atas)" and the package name is unchanged
(`com.thinkerror.xiaozhi`), so uninstall the upstream app first if you are
switching, because this build is signed with a different key.

## Build

Requirements: Flutter 3.50.1, JDK 17, Android SDK 35.

```bash
flutter pub get
flutter build apk --release
```

The APK lands at `build/app/outputs/flutter-apk/app-release.apk`.

A GitHub Actions workflow (`.github/workflows/build-apk.yml`) builds the APK
on every push to `main` and uploads it as the `app-release` artifact.

Binary image assets (launcher icons, app icon, iOS artwork) and the Gradle
wrapper jar are not stored in this repo; the workflow restores them from the
upstream `v1.0.0+3` tag and from the Gradle project before building.

## Signing

For a signed release build, create `android/key.properties`:

```properties
storeFile=/path/to/your.keystore
storePassword=<store password>
keyAlias=<key alias>
keyPassword=<key password>
```

Without `key.properties` the release build falls back to the debug keys, which
is what the CI workflow does. A debug-signed APK installs and runs fine, but
a later release-signed APK will not install over it — uninstall first.

## Pairing

1. Install the APK and open the app. It shows a 6-digit activation code.
2. In the [xiaozhi.me console](https://xiaozhi.me/console/agents), open your
   agent and use **Add Device** to enter the code.
3. Check **Settings** in the app: the OTA and WebSocket URLs should already
   point at `api.tenclass.net` (xiaozhi.me). Do not change them.

## Test

1. Hold to talk — the assistant should hear the camcorder (top) microphone.
2. Type a message — it must work even with no working microphone.
3. Ask "what do you see?" — the camera opens, you snap a photo, and the
   assistant answers from it. If the tool answers "Image explain URL or token
   is not set", the server did not provide a vision endpoint for this agent.

## Credits

Upstream app: [liu731/xiaozhi](https://github.com/liu731/xiaozhi) (see
`LICENSE`). Xiaozhi server and protocol: [xiaozhi.me](https://xiaozhi.me).
