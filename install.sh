#!/usr/bin/env bash
set -euo pipefail

# TinyASR Cantonese installer for Apple Silicon Macs (macOS 13+).
# Builds the native Swift menu-bar app locally, downloads upstream TinyASR
# engine and language packs (yue.tzf + en-ru-uk.tzf), signs with a local
# certificate so macOS permissions survive rebuilds, and installs to /Applications.

APP_NAME="TinyASR Cantonese"
BUNDLE_ID="local.tinyasr-cantonese"
DEST="/Applications/${APP_NAME}.app"
CERT_NAME="TinyASR Cantonese Local"
TINYASR_DESKTOP_URL="https://github.com/rmay1er/tinyasr-desktop/releases/download/v0.3.4/tinyasr-desktop-0.3.4-darwin-arm64.tar.gz"
YUE_MODEL_URL="https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/yue.tzf.gz"
REPO_RAW_BASE="https://raw.githubusercontent.com/ritchiewlc/tinyasr-cantonese/main"

ADD_LOGIN_ITEM=0
OPEN_AFTER=1
for arg in "$@"; do
  case "$arg" in
    --login) ADD_LOGIN_ITEM=1 ;;
    --no-open) OPEN_AFTER=0 ;;
    *) echo "Unknown option: $arg (supported: --login, --no-open)"; exit 1 ;;
  esac
done

# 1. Pre-flight checks
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: macOS only."
  exit 1
fi
if [[ "$(uname -m)" != "arm64" ]]; then
  echo "Error: Apple Silicon (arm64) Mac required."
  exit 1
fi
if ! command -v swiftc >/dev/null 2>&1; then
  echo "Error: swiftc not found. Install Xcode Command Line Tools first: xcode-select --install"
  exit 1
fi
if ! command -v openssl >/dev/null 2>&1; then
  echo "Error: openssl not found."
  exit 1
fi

TMPDIR_WORK="$(mktemp -d)"
cleanup() { rm -rf "$TMPDIR_WORK"; }
trap cleanup EXIT

SCRIPT_DIR=""
if [[ -n "${BASH_SOURCE[0]:-}" && -f "${BASH_SOURCE[0]}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi

# 2. Fetch source files (use local repo if cloned, otherwise fetch from GitHub)
if [[ -n "$SCRIPT_DIR" && -f "$SCRIPT_DIR/src/main.swift" ]]; then
  SRC_SWIFT="$SCRIPT_DIR/src/main.swift"
  ENTITLEMENTS="$SCRIPT_DIR/entitlements.plist"
else
  echo "[1/5] Downloading source files from GitHub..."
  mkdir -p "$TMPDIR_WORK/src"
  curl -fsSL "$REPO_RAW_BASE/src/main.swift" -o "$TMPDIR_WORK/src/main.swift"
  curl -fsSL "$REPO_RAW_BASE/entitlements.plist" -o "$TMPDIR_WORK/entitlements.plist"
  SRC_SWIFT="$TMPDIR_WORK/src/main.swift"
  ENTITLEMENTS="$TMPDIR_WORK/entitlements.plist"
fi

# 3. Download upstream prebuilt TinyASR engine + English pack + Cantonese pack
echo "[2/5] Downloading TinyASR engine (tasr-bin), VAD, and en-ru-uk.tzf (~43 MB)..."
curl -fsSL -o "$TMPDIR_WORK/tinyasr-desktop.tar.gz" "$TINYASR_DESKTOP_URL"
tar -xzf "$TMPDIR_WORK/tinyasr-desktop.tar.gz" -C "$TMPDIR_WORK"
UPSTREAM_APP="$(find "$TMPDIR_WORK" -maxdepth 2 -name "*.app" | head -n 1)"
if [[ -z "$UPSTREAM_APP" || ! -f "$UPSTREAM_APP/Contents/Resources/tasr-bin" ]]; then
  echo "Error: could not locate tasr-bin in upstream archive."
  exit 1
fi

echo "[3/5] Downloading Telegram TinyASR Cantonese + English hybrid pack yue.tzf (~38 MB)..."
curl -fsSL "$YUE_MODEL_URL" | gunzip > "$TMPDIR_WORK/yue.tzf"

# 4. Build native Swift menu-bar app
echo "[4/5] Compiling ${APP_NAME}.app for Apple Silicon..."
pkill -f "$APP_NAME" 2>/dev/null || true
sleep 0.3

STAGE="$TMPDIR_WORK/${APP_NAME}.app"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources/models"

swiftc -O -target arm64-apple-macos13.0 \
  -framework Cocoa -framework AVFoundation -framework ApplicationServices -framework Carbon \
  "$SRC_SWIFT" -o "$STAGE/Contents/MacOS/${APP_NAME}"

cp "$UPSTREAM_APP/Contents/Resources/tasr-bin" "$STAGE/Contents/Resources/tasr-bin"
chmod +x "$STAGE/Contents/Resources/tasr-bin"
cp "$UPSTREAM_APP/Contents/Resources/models/silero_vad.onnx" "$STAGE/Contents/Resources/models/silero_vad.onnx"
cp "$UPSTREAM_APP/Contents/Resources/models/en-ru-uk.tzf" "$STAGE/Contents/Resources/models/en-ru-uk.tzf"
cp "$TMPDIR_WORK/yue.tzf" "$STAGE/Contents/Resources/models/yue.tzf"
cp "$UPSTREAM_APP/Contents/Resources/AppIcon.icns" "$STAGE/Contents/Resources/AppIcon.icns"
cp "$UPSTREAM_APP/Contents/Resources/LICENSE" "$STAGE/Contents/Resources/LICENSE"
cp "$UPSTREAM_APP/Contents/Resources/THIRD_PARTY_LICENSES" "$STAGE/Contents/Resources/THIRD_PARTY_LICENSES"

cat > "$STAGE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDisplayName</key>
	<string>${APP_NAME}</string>
	<key>CFBundleExecutable</key>
	<string>${APP_NAME}</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon.icns</string>
	<key>CFBundleIdentifier</key>
	<string>${BUNDLE_ID}</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>${APP_NAME}</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>13.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSMicrophoneUsageDescription</key>
	<string>TinyASR Cantonese records your voice to transcribe Cantonese and English locally on this Mac.</string>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
	<key>NSSupportsAutomaticGraphicsSwitching</key>
	<true/>
</dict>
</plist>
EOF

# 5. Ensure persistent local Code Signing certificate (so macOS keeps Accessibility permissions across rebuilds)
echo "[5/5] Signing and installing to ${DEST}..."
if ! security find-identity -p codesigning | grep -q "$CERT_NAME"; then
  CERT_CFG="$TMPDIR_WORK/cert.cfg"
  cat > "$CERT_CFG" << 'EOF'
[ req ]
default_bits       = 2048
distinguished_name = dn
x509_extensions    = v3_codesign
prompt             = no

[ dn ]
CN = TinyASR Cantonese Local

[ v3_codesign ]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
subjectKeyIdentifier = hash
EOF
  openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$TMPDIR_WORK/key.pem" \
    -out "$TMPDIR_WORK/cert.pem" \
    -days 3650 \
    -config "$CERT_CFG" >/dev/null 2>&1
  openssl pkcs12 -export -legacy \
    -inkey "$TMPDIR_WORK/key.pem" \
    -in "$TMPDIR_WORK/cert.pem" \
    -out "$TMPDIR_WORK/ident.p12" \
    -passout pass:tinyasrlocal >/dev/null 2>&1
  security import "$TMPDIR_WORK/ident.p12" \
    -k "$HOME/Library/Keychains/login.keychain-db" \
    -P tinyasrlocal \
    -T /usr/bin/codesign >/dev/null
fi

rm -rf "$DEST"
mv "$STAGE" "$DEST"
xattr -d com.apple.quarantine "$DEST" 2>/dev/null || true

codesign --force --options runtime --timestamp=none --sign "$CERT_NAME" "$DEST/Contents/Resources/tasr-bin"
codesign --force --options runtime --timestamp=none --entitlements "$ENTITLEMENTS" --sign "$CERT_NAME" "$DEST"
codesign --verify --deep --strict "$DEST"

if [[ "$ADD_LOGIN_ITEM" == "1" ]]; then
  osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"${DEST}\", hidden:true}" >/dev/null 2>&1 || true
  echo "Added ${APP_NAME} to Login Items."
fi

echo ""
echo "Done: installed ${DEST} (~85 MB, 100% offline)."
echo ""
echo "One-time permission setup:"
echo "  1. Allow Microphone when prompted."
echo "  2. Open System Settings > Privacy & Security > Accessibility"
echo "     (named 'Device Control and Data Access' on macOS 27+),"
echo "     add /Applications/TinyASR Cantonese.app, and toggle it ON."
echo ""
echo "Default shortcut: press Left Command + Left Option to start, press again to stop and paste."

if [[ "$OPEN_AFTER" == "1" ]]; then
  open "$DEST"
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
fi
