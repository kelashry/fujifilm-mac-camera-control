#!/bin/bash
# Builds "Camera Control.app" in the project folder, with the Claude extension inside it.
# Set UNIVERSAL=1 to build for both Apple silicon and Intel Macs.
set -euo pipefail
cd "$(dirname "$0")/.."
options=(-c release)
if [[ "${UNIVERSAL:-}" == 1 ]]; then options+=(--arch arm64 --arch x86_64); fi
swift build "${options[@]}"
built="$(swift build "${options[@]}" --show-bin-path)"

# Signed in a temporary folder: macOS tags files in Documents, and codesign rejects those tags.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

sign() { # A fixed requirement lets macOS remember permissions after a rebuild.
    codesign --force --sign - --identifier "$1" -r="designated => identifier \"$1\"" "$2"
}

app="$work/Camera Control.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/extension/server"
cp "$built/CameraControl" "$built/camera-mcp" "$app/Contents/MacOS/"
cp scripts/Info.plist "$app/Contents/"
cp assets/AppIcon.icns "$app/Contents/Resources/"
xattr -cr "$app"
sign local.cameracontrol.mcp "$app/Contents/MacOS/camera-mcp"

cp scripts/manifest.json "$work/extension/"
cp assets/icon.png "$work/extension/"
cp "$app/Contents/MacOS/camera-mcp" "$work/extension/server/"
(cd "$work/extension" && zip -qrX "$app/Contents/Resources/Camera Control.mcpb" .)

sign local.cameracontrol.app "$app"
codesign --verify --strict "$app"
rm -rf "Camera Control.app"
ditto "$app" "Camera Control.app"
codesign --verify "Camera Control.app"
echo "Built Camera Control.app"
