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

SAVER_NAME="Auradrift"
SAVER_DIR="${REPO_ROOT}/dist/${SAVER_NAME}.saver"
SAVER_CONTENTS_DIR="${SAVER_DIR}/Contents"
SAVER_MACOS_DIR="${SAVER_CONTENTS_DIR}/MacOS"
SAVER_RESOURCES_DIR="${SAVER_CONTENTS_DIR}/Resources"
SAVER_EXEC_NAME="AuradriftSaver"

cd "$REPO_ROOT"

echo "Building ${APP_NAME} & ${SAVER_NAME}.saver (release)..."
TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-cache swift build -c release \
  --disable-sandbox \
  --scratch-path "${SCRATCH_PATH}"

BIN_DIR="$(TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-cache swift build -c release \
  --disable-sandbox \
  --scratch-path "${SCRATCH_PATH}" \
  --show-bin-path)"

BINARY_PATH="${BIN_DIR}/WallpaperApp"
BUNDLE_PATH="${BIN_DIR}/auradrift_MetalRenderer.bundle"
SAVER_ARCHIVE_PATH="${BIN_DIR}/libAuradriftSaver.a"

if [[ ! -x "$BINARY_PATH" ]]; then
  echo "Error: built binary not found at $BINARY_PATH" >&2
  exit 1
fi

if [[ ! -d "$BUNDLE_PATH" ]]; then
  echo "Error: resource bundle not found at $BUNDLE_PATH" >&2
  exit 1
fi

if [[ ! -f "$SAVER_ARCHIVE_PATH" ]]; then
  echo "Error: AuradriftSaver archive not found at $SAVER_ARCHIVE_PATH" >&2
  exit 1
fi

# 1. Assemble and sign Auradrift.saver (MH_BUNDLE)
rm -rf "$SAVER_DIR"
mkdir -p "$SAVER_MACOS_DIR" "$SAVER_RESOURCES_DIR"

ARCH="$(uname -m)"
SDK_PATH="$(xcrun --show-sdk-path)"
EMPTY_SWIFT="${SCRATCH_PATH}/saver_entry.swift"
: > "$EMPTY_SWIFT"
TMPDIR=/tmp CLANG_MODULE_CACHE_PATH=/tmp/clang-cache swiftc \
  -target "${ARCH}-apple-macosx14.0" \
  -sdk "$SDK_PATH" \
  -module-cache-path /tmp/clang-cache \
  -parse-as-library "$EMPTY_SWIFT" \
  -Xlinker -bundle \
  -Xlinker -force_load -Xlinker "$SAVER_ARCHIVE_PATH" \
  -framework Accelerate \
  -framework AppKit \
  -framework CoreAudio \
  -framework Metal \
  -framework MetalKit \
  -framework QuartzCore \
  -framework AVFoundation \
  -framework CoreMedia \
  -framework CoreVideo \
  -framework CoreGraphics \
  -framework CoreImage \
  -framework ImageIO \
  -framework IOKit \
  -framework ScreenSaver \
  -o "${SAVER_MACOS_DIR}/${SAVER_EXEC_NAME}"

chmod +x "${SAVER_MACOS_DIR}/${SAVER_EXEC_NAME}"
cp -R "$BUNDLE_PATH" "${SAVER_RESOURCES_DIR}/auradrift_MetalRenderer.bundle"

cat > "${SAVER_CONTENTS_DIR}/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>Auradrift</string>
	<key>CFBundleDisplayName</key>
	<string>Auradrift</string>
	<key>CFBundleIdentifier</key>
	<string>dev.blankde.auradrift.saver</string>
	<key>CFBundleExecutable</key>
	<string>AuradriftSaver</string>
	<key>CFBundlePackageType</key>
	<string>BNDL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSPrincipalClass</key>
	<string>AuradriftScreenSaverView</string>
</dict>
</plist>
PLIST

echo "Ad-hoc signing ${SAVER_DIR}..."
codesign --force --deep --sign - "$SAVER_DIR"

# 2. Assemble and sign Auradrift.app (embedding Auradrift.saver)
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BINARY_PATH" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"
cp -R "$BUNDLE_PATH" "${RESOURCES_DIR}/auradrift_MetalRenderer.bundle"
cp -R "$SAVER_DIR" "${RESOURCES_DIR}/${SAVER_NAME}.saver"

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
	<key>NSAudioCaptureUsageDescription</key>
	<string>Auradrift analyzes system audio in real time to make Nebula clouds react to your music.</string>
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

  USER_SAVER_DIR="${HOME}/Library/Screen Savers/${SAVER_NAME}.saver"
  if [[ -d "$USER_SAVER_DIR" ]]; then
    echo "Updating existing Screen Saver at ${USER_SAVER_DIR}..."
    rm -rf "$USER_SAVER_DIR"
    cp -R "$SAVER_DIR" "$USER_SAVER_DIR"
  fi
fi

echo "Built: ${APP_DIR} (with embedded ${SAVER_NAME}.saver)"
