#!/usr/bin/env zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
REPO_ROOT="${SCRIPT_DIR:h}"
SCRATCH_PATH="/tmp/wallpaper-build-release"
APP_NAME="Auradrift"
APP_DIR="${REPO_ROOT}/dist/${APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

cd "$REPO_ROOT"

echo "Building ${APP_NAME} (release)..."
TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-cache swift build -c release \
  --build-system native \
  --disable-sandbox \
  --scratch-path "${SCRATCH_PATH}"

BIN_DIR="$(TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-cache swift build -c release \
  --build-system native \
  --disable-sandbox \
  --scratch-path "${SCRATCH_PATH}" \
  --show-bin-path)"

BINARY_PATH="${BIN_DIR}/WallpaperApp"
BUNDLE_PATH="${BIN_DIR}/auradrift_MetalRenderer.bundle"

if [[ ! -x "$BINARY_PATH" ]]; then
  echo "Error: built binary not found at $BINARY_PATH" >&2
  exit 1
fi

if [[ ! -d "$BUNDLE_PATH" ]]; then
  echo "Error: resource bundle not found at $BUNDLE_PATH" >&2
  exit 1
fi

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BINARY_PATH" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"
cp -R "$BUNDLE_PATH" "${RESOURCES_DIR}/auradrift_MetalRenderer.bundle"

if [[ -f "${REPO_ROOT}/Assets/AppIcon.icns" ]]; then
  cp "${REPO_ROOT}/Assets/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

cat > "${CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>Auradrift</string>
	<key>CFBundleDisplayName</key>
	<string>Auradrift</string>
	<key>CFBundleIdentifier</key>
	<string>dev.blankde.auradrift</string>
	<key>CFBundleExecutable</key>
	<string>Auradrift</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSSupportsAutomaticGraphicsSwitching</key>
	<true/>
</dict>
</plist>
PLIST

echo "Ad-hoc signing ${APP_DIR}..."
codesign --force --deep --sign - "$APP_DIR"

if [[ "${1:-}" == "--install" ]]; then
  echo "Installing to /Applications/${APP_NAME}.app..."
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "$APP_DIR" "/Applications/${APP_NAME}.app"
  echo "Installed: /Applications/${APP_NAME}.app"
fi

echo "Built: ${APP_DIR}"
