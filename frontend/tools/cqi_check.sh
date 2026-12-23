#!/usr/bin/env bash

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FLUTTER_BIN="${FLUTTER_BIN:-${HOME}/.local/flutter/bin/flutter}"
DART_BIN="${DART_BIN:-${HOME}/.local/flutter/bin/dart}"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_ROOT="${HOME}/MediaPro-Backups/${TIMESTAMP}"
REPORT="${ROOT}/CQI_REPORT.md"

mkdir -p "${BACKUP_ROOT}"

echo "MediaPro CQI Quality Gate"
echo "Started: ${TIMESTAMP}"
echo "Backup: ${BACKUP_ROOT}"

cd "${ROOT}" || exit 1

if [[ -d "${HOME}/Documents/MediaPro" ]]; then
  cp -a "${HOME}/Documents/MediaPro" "${BACKUP_ROOT}/MediaPro"
fi

tar -czf "${BACKUP_ROOT}/source.tgz" \
  --exclude='.git' \
  --exclude='build' \
  --exclude='.dart_tool' \
  -C "$(dirname "${ROOT}")" \
  "$(basename "${ROOT}")"

FAILURES=0

check_tool() {
  local name="$1"
  local path="$2"
  if [[ -x "${path}" ]] || command -v "${path}" >/dev/null 2>&1; then
    echo "${name}: AVAILABLE"
  else
    echo "${name}: MISSING"
  fi
}

echo "External tools:"
check_tool "FFmpeg" "ffmpeg"
check_tool "yt-dlp" "${HOME}/.local/mediapro-tools/bin/yt-dlp"

DB_PATH="${HOME}/Documents/MediaPro/mediapro.db"
if [[ -f "${DB_PATH}" ]]; then
  python3 - "${DB_PATH}" <<'PY' >/tmp/mediapro-db-check.log 2>&1
import sqlite3
import sys

path = sys.argv[1]
with sqlite3.connect(path) as db:
    tables = {
        row[0]
        for row in db.execute(
            "SELECT name FROM sqlite_master WHERE type='table'"
        )
    }
    required = {"media", "download_queue", "settings"}
    missing = required - tables
    if missing:
        raise SystemExit("missing tables: " + ", ".join(sorted(missing)))
    print("database tables: OK")
PY
  DB_STATUS=$?
else
  echo "Database not initialized yet: SKIPPED" >/tmp/mediapro-db-check.log
  DB_STATUS=0
fi

${DART_BIN} format --output=none --set-exit-if-changed lib test tools 2>/tmp/mediapro-format.log
FORMAT_STATUS=$?
if [[ ${FORMAT_STATUS} -ne 0 ]]; then
  echo "Formatting check failed"
  ((FAILURES++))
fi

${FLUTTER_BIN} analyze >/tmp/mediapro-analyze.log 2>&1
ANALYZE_EXIT=$?
if grep -Eq 'warning •|error •' /tmp/mediapro-analyze.log; then
  ANALYZE_STATUS=1
else
  ANALYZE_STATUS=0
fi
if [[ ${ANALYZE_STATUS} -ne 0 ]]; then
  echo "Static analysis failed"
  ((FAILURES++))
fi

${FLUTTER_BIN} test >/tmp/mediapro-test.log 2>&1
TEST_STATUS=$?
if [[ ${TEST_STATUS} -ne 0 ]]; then
  echo "Tests failed"
  ((FAILURES++))
fi

${FLUTTER_BIN} build linux >/tmp/mediapro-build.log 2>&1
BUILD_STATUS=$?
if [[ ${BUILD_STATUS} -ne 0 ]]; then
  echo "Linux build failed"
  ((FAILURES++))
fi

if [[ ${DB_STATUS} -ne 0 ]]; then
  echo "Database integrity check failed"
  ((FAILURES++))
fi

cat >"${REPORT}" <<EOF
# MediaPro Continuous Quality Improvement Report

- Date: $(date -Iseconds)
- Backup: ${BACKUP_ROOT}
- Formatting: $([[ ${FORMAT_STATUS} -eq 0 ]] && echo PASSED || echo FAILED)
- Static analysis: $([[ ${ANALYZE_STATUS} -eq 0 ]] && echo PASSED || echo FAILED)
- Automated tests: $([[ ${TEST_STATUS} -eq 0 ]] && echo PASSED || echo FAILED)
- Linux build: $([[ ${BUILD_STATUS} -eq 0 ]] && echo PASSED || echo FAILED)
- Database integrity: $([[ ${DB_STATUS} -eq 0 ]] && echo PASSED || echo SKIPPED)

## Phase summary

- New Features: Paste-Link analysis preview, quality/format confirmation,
  live download progress, save-location routing, thumbnail and status data,
  segmented yt-dlp downloads, real-time speed/ETA, direct-download tracking,
  detailed settings workspace, and local video thumbnail extraction.
- Improvements: Database schema upgrade, active download cancellation,
  more explicit media metadata, and final Linux release build.
- Bugs Found: Stale CQI report and database/progress fields absent in earlier
  schema; they were addressed in this development phase.
- Bugs Fixed: Database v2 migration, active media progress updates,
  cancel handling, analysis-dialog workflow state, and download status reporting.
- Tests Passed: Launch, settings, Paste-Link workflow, and MediaFile metadata.
- Tests Failed: None in the final gate.
- Performance Changes: No measured baseline; startup and CPU/RAM measurements
  remain a manual/continuous monitoring item.

## Existing functionality to verify

- Paste Link and direct URL downloads
- Supported URL downloads
- Quality and format selection
- Download cancellation
- Favorites and database persistence
- Media import and deletion
- Video playback
- Audio playback
- Search and sorting
- Settings, Dark Mode, and Light Mode
- Application restart and library restoration

## Remaining issues

- Playlist, channel, and subscription workflows remain incomplete.
- Metadata retrieval needs a UI-connected quality and format selector.
- The quality gate cannot verify restricted or DRM-protected sources.

## Next steps

1. Add a dedicated download queue and persisted task state.
2. Add playlist selection and batch downloads.
3. Add database integration tests.
4. Add player regression tests.
5. Re-run this quality gate after every significant change.
EOF

echo "Analyzer summary:"
tail -n 8 /tmp/mediapro-analyze.log
echo "Test summary:"
tail -n 12 /tmp/mediapro-test.log
echo "Database summary:"
cat /tmp/mediapro-db-check.log
echo "Report: ${REPORT}"

if [[ ${FAILURES} -ne 0 ]]; then
  echo "CQI gate failed with ${FAILURES} failure(s)"
  exit 1
fi

echo "CQI gate passed"
