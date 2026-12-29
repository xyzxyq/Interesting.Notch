#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DEMO_DIR="$(mktemp -d /tmp/interestingnotch-demos.XXXXXX)"
trap 'rm -rf "$DEMO_DIR"' EXIT
# Export only the artwork; never initialize or mutate the system cursor registry.
sed '/^struct PointerImage/,$d' boringNotch/managers/PaperPlanePointer.swift > "$DEMO_DIR/PointerArtwork.swift"
# Keep the drawing code, without starting display observers or the Codex bridge.
sed '/^import Defaults/d; /private var onBattery/,$d' boringNotch/components/Notch/NotchShape.swift > "$DEMO_DIR/Shape.swift"
echo '}' >> "$DEMO_DIR/Shape.swift"
sed -n '/^struct CodexFuel:/,/^}/p' boringNotch/managers/CodexActivity.swift >> "$DEMO_DIR/Shape.swift"
xcrun swiftc -swift-version 5 -D EDGE_CHECKS \
  "$DEMO_DIR/Shape.swift" \
  boringNotch/components/Notch/MusicEdgeEffect.swift \
  boringNotch/components/Notch/CodexNotchEffect.swift \
  boringNotch/components/Notch/CodexPullCord.swift \
  "$DEMO_DIR/PointerArtwork.swift" \
  scripts/RenderReadmeDemos.swift -o "$DEMO_DIR/render"
"$DEMO_DIR/render"
