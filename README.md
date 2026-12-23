# MediaPro Downloader — Starter v1.0

A cross-platform Flutter starter for personal media downloads, local media playback, and an optional Node.js API.

## Included
- Flutter app targets: Android, iOS, Windows, and Web (subject to plugin/platform support).
- Direct HTTP/HTTPS file downloading with progress and cancel.
- Local media file import.
- Local library list, delete, audio playback, and video playback.
- Dark/light theme toggle.
- Node.js API health, capability, and URL validation endpoints.

## Important source limitations
Facebook and TikTok do not provide unrestricted third-party downloading of arbitrary posts. This starter intentionally does not scrape, bypass login, defeat DRM, or circumvent platform controls. Integrate only official APIs and approved media export/download flows for which you have permission. Direct links must point to files that the user is authorized to download.

## Run the Flutter app
1. Install Flutter SDK and platform toolchains.
2. Open a terminal in `frontend/`.
3. Run `flutter create .` if platform folders are not generated yet.
4. Run `flutter pub get`.
5. Run `flutter run` (choose an available device).

Build examples:
- Android: `flutter build apk --release`
- Windows: `flutter build windows --release` (on Windows)
- Web: `flutter build web --release`
- iOS: `flutter build ios --release` (on macOS with Xcode)

Some Flutter plugins have platform-specific support. Background audio on Android/iOS and Web support need additional platform configuration before production release.

## Run the backend
1. Install Node.js 20 or newer.
2. In `backend/`, run `npm install`.
3. Copy `.env.example` to `.env` if you want custom settings.
4. Run `npm start`.
5. Check `http://localhost:3000/api/health`.

## Current MVP notes
- The quality selector is a UI preference only for now. It cannot create a resolution that the source URL does not provide. To offer multiple resolutions, a permitted provider/API must return separate authorized media URLs or a manifest.
- WAV/FLAC/MP3 are playable only when the device/plugin supports the given codec/container.
- The current download task supports progress and cancellation. Persistent pause/resume, a database-backed library, playlists, and true background download service are production-phase tasks.
- The backend is a minimal API starter; the Flutter direct-file downloader currently downloads directly to the device and does not require the backend.
