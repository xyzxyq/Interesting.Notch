#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
CONFIGURATION=Debug
if [ "$MODE" = "--release" ]; then CONFIGURATION=Release; fi
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DERIVED_DATA="$ROOT_DIR/build/DerivedData"
BUILT_APP="$DERIVED_DATA/Build/Products/$CONFIGURATION/Interesting Notch.app"
APP_BUNDLE="$HOME/Applications/InterestingNotch $CONFIGURATION.app"
APP_BINARY="$APP_BUNDLE/Contents/MacOS/Interesting Notch"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

case "$MODE" in
  run|--release|--debug|debug|--logs|logs|--telemetry|telemetry|--verify|verify) ;;
  *) echo "usage: $0 [run|--release|--debug|--logs|--telemetry|--verify]" >&2; exit 2 ;;
esac

# Never signal the installed app or a different configuration.
stop_local_build() {
  local pid path
  for pid in $(pgrep -x 'Interesting Notch' || true); do
    path=$(ps -ww -p "$pid" -o comm=) || continue
    if [ "$path" != "$APP_BINARY" ]; then
      echo "Quit the other copy before launching this build: $path" >&2
      return 1
    fi
  done
  for pid in $(pgrep -x 'Interesting Notch' || true); do
    if [ "$(ps -ww -p "$pid" -o comm=)" = "$APP_BINARY" ]; then
      kill -TERM "$pid" 2>/dev/null || true
    fi
  done
  for _ in {1..50}; do
    pgrep -x 'Interesting Notch' >/dev/null || return 0
    sleep 0.1
  done
  echo 'Existing application did not exit; leaving it in place.' >&2
  return 1
}

cd "$ROOT_DIR"
xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED_DATA" CODE_SIGNING_ALLOWED=NO build
# Sign on the local volume: external disks recreate AppleDouble files during signing.
mkdir -p "$(dirname "$APP_BUNDLE")"
STAGE="$(mktemp -d "$HOME/Applications/.notch-build.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
STAGED_APP="$STAGE/Interesting Notch.app"
rsync -a --exclude='._*' "$BUILT_APP/" "$STAGED_APP/"
mkdir -p "$STAGED_APP/Contents/Resources/Licenses/LICENSES"
cp LICENSE THIRD_PARTY_LICENSES THIRD_PARTY_NOTICES.md "$STAGED_APP/Contents/Resources/Licenses/"
cp LICENSES/MPL-2.0.txt "$STAGED_APP/Contents/Resources/Licenses/LICENSES/"
python3 scripts/sign-development.py "$STAGED_APP"

stop_local_build
BACKUP=""
if [ -d "$APP_BUNDLE" ]; then
  BACKUP="$APP_BUNDLE.backup-$(date +%Y%m%d-%H%M%S)-$$.app"
  mv "$APP_BUNDLE" "$BACKUP"
fi
if ! mv "$STAGED_APP" "$APP_BUNDLE"; then
  if [ -n "$BACKUP" ]; then mv "$BACKUP" "$APP_BUNDLE"; fi
  exit 1
fi

case "$MODE" in
  run|--release)
    /usr/bin/open -n "$APP_BUNDLE"
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs|--telemetry|telemetry)
    /usr/bin/open -n "$APP_BUNDLE"
    /usr/bin/log stream --info --style compact --predicate 'process == "Interesting Notch"'
    ;;
  --verify|verify)
    /usr/bin/open -n "$APP_BUNDLE"
    sleep 1
    pid=$(pgrep -x 'Interesting Notch')
    [[ "$pid" =~ ^[0-9]+$ ]] && [ "$(ps -ww -p "$pid" -o comm=)" = "$APP_BINARY" ]
    ;;
esac
