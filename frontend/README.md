# MediaPro

MediaPro is a free personal desktop media downloader and offline library for
Linux and Windows.

## Development

```bash
flutter pub get
flutter analyze
flutter test
flutter build linux
```

## Quality Gate

Run the complete local validation and backup gate before a release:

```bash
./tools/cqi_check.sh
```

The script creates timestamped backups, validates formatting, runs static
analysis and tests, builds the Linux release, and writes `CQI_REPORT.md`.
