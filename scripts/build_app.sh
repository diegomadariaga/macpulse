#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MacPulse"
BUNDLE_ID="com.diegomadariaga.macpulse"
VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
UPDATE_SIGNING_PUBLIC_KEY="${UPDATE_SIGNING_PUBLIC_KEY:-}"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DIRECT_DIR="$ROOT_DIR/.build/direct"
INSTALL_TO_APPLICATIONS=false
BUILD_CONFIG="release"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug)
            BUILD_CONFIG="debug"
            shift
            ;;
        --install)
            INSTALL_TO_APPLICATIONS=true
            shift
            ;;
        --version)
            if [[ $# -lt 2 ]]; then
                echo "Error: --version requiere un valor (ej. 1.0.0)"
                exit 1
            fi
            VERSION="$2"
            shift 2
            ;;
        --build-number)
            if [[ $# -lt 2 ]]; then
                echo "Error: --build-number requiere un valor numérico"
                exit 1
            fi
            BUILD_NUMBER="$2"
            shift 2
            ;;
        *)
            echo "Uso: $0 [--debug] [--install] [--version X.Y.Z] [--build-number N]"
            exit 1
            ;;
    esac
done

echo "→ Compilando $APP_NAME en modo $BUILD_CONFIG (Apple Silicon, Swift 6)..."
cd "$ROOT_DIR"

BIN_PATH=""
BUILD_LOG="$(mktemp "${TMPDIR:-/tmp}/macpulse-build.XXXXXX")"
trap 'rm -f "$BUILD_LOG"' EXIT

if command -v swift >/dev/null 2>&1 && swift build -c "$BUILD_CONFIG" >"$BUILD_LOG" 2>&1; then
    BIN_PATH="$ROOT_DIR/.build/$BUILD_CONFIG/$APP_NAME"
else
    if command -v xcrun >/dev/null 2>&1 && xcrun --find xctest >/dev/null 2>&1; then
        echo "Error: falló 'swift build -c $BUILD_CONFIG':" >&2
        cat "$BUILD_LOG" >&2
        exit 1
    fi
    echo "  (Usando compilación directa con swiftc para CommandLineTools)"
    rm -rf "$DIRECT_DIR"
    mkdir -p "$DIRECT_DIR"
    SDK="$(xcrun --show-sdk-path)"
    CORE_FILES=()
    while IFS= read -r f; do CORE_FILES+=("$f"); done < <(find Sources/MacPulseCore -name '*.swift' | sort)
    APP_FILES=()
    while IFS= read -r f; do APP_FILES+=("$f"); done < <(find Sources/MacPulse -name '*.swift' | sort)

    if [[ "$BUILD_CONFIG" == "debug" ]]; then
        SWIFTC_OPT_FLAGS=(-Onone)
    else
        SWIFTC_OPT_FLAGS=(-O -wmo)
    fi

    swiftc "${SWIFTC_OPT_FLAGS[@]}" -swift-version 6 -target arm64-apple-macosx14.0 -sdk "$SDK" \
        -framework AppKit -framework SwiftUI -framework IOKit -framework Network -framework CoreWLAN -framework Security -framework UserNotifications -framework Carbon \
        -emit-module -emit-object -parse-as-library \
        -module-name MacPulseCore \
        -emit-module-path "$DIRECT_DIR/MacPulseCore.swiftmodule" \
        -o "$DIRECT_DIR/MacPulseCore.o" \
        "${CORE_FILES[@]}"

    swiftc "${SWIFTC_OPT_FLAGS[@]}" -swift-version 6 -target arm64-apple-macosx14.0 -sdk "$SDK" \
        -I "$DIRECT_DIR" \
        -framework AppKit -framework SwiftUI -framework IOKit -framework Network -framework CoreWLAN -framework Security -framework UserNotifications -framework Carbon -framework AppIntents \
        -parse-as-library \
        "$DIRECT_DIR/MacPulseCore.o" \
        "${APP_FILES[@]}" \
        -o "$DIRECT_DIR/$APP_NAME"

    BIN_PATH="$DIRECT_DIR/$APP_NAME"
fi

if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: no se encontró el binario en $BIN_PATH"
    exit 1
fi

echo "→ Creando bundle $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
if [[ -f "$ROOT_DIR/Sources/MacPulse/Resources/PrivacyInfo.xcprivacy" ]]; then
    cp "$ROOT_DIR/Sources/MacPulse/Resources/PrivacyInfo.xcprivacy" "$APP_BUNDLE/Contents/Resources/PrivacyInfo.xcprivacy"
fi
if [[ -f "$ROOT_DIR/Sources/MacPulse/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Sources/MacPulse/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
for lproj in "$ROOT_DIR/Sources/MacPulse/Resources/"*.lproj; do
    if [[ -d "$lproj" ]]; then
        cp -R "$lproj" "$APP_BUNDLE/Contents/Resources/"
    fi
done

# Derivar CFBundleVersion numérico creciente a partir de SemVer si no se especificó
if [[ -z "$BUILD_NUMBER" ]]; then
    BASE_VER="${VERSION%%[-+]*}"
    IFS='.' read -r V_MAJ V_MIN V_PAT <<< "$BASE_VER"
    if [[ "${V_MAJ:-}" =~ ^[0-9]+$ && "${V_MIN:-}" =~ ^[0-9]+$ && "${V_PAT:-}" =~ ^[0-9]+$ ]]; then
        BUILD_NUMBER="$((10#$V_MAJ * 10000 + 10#$V_MIN * 100 + 10#$V_PAT))"
    else
        BUILD_NUMBER="1"
    fi
fi

UPDATE_KEY_PLIST=""
if [[ -n "$UPDATE_SIGNING_PUBLIC_KEY" ]]; then
    UPDATE_KEY_PLIST="    <key>MacPulseUpdatePublicKey</key>
    <string>${UPDATE_SIGNING_PUBLIC_KEY}</string>"
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>es</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>es</string>
        <string>en</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>ITSAppUsesNonExemptEncryption</key>
    <false/>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>MacPulse usa la red local para descubrir y controlar televisores Android TV / Google TV cuando activas la función de control remoto.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_androidtvremote2._tcp</string>
        <string>_googlecast._tcp</string>
    </array>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
${UPDATE_KEY_PLIST}
</dict>
</plist>
EOF

WIDGET_BIN="$ROOT_DIR/.build/$BUILD_CONFIG/MacPulseWidget"
if [[ -f "$WIDGET_BIN" ]]; then
    WIDGET_APPEX="$APP_BUNDLE/Contents/PlugIns/MacPulseWidget.appex"
    mkdir -p "$WIDGET_APPEX/Contents/MacOS"
    cp "$WIDGET_BIN" "$WIDGET_APPEX/Contents/MacOS/MacPulseWidget"
    chmod +x "$WIDGET_APPEX/Contents/MacOS/MacPulseWidget"
    cat > "$WIDGET_APPEX/Contents/Info.plist" <<WEOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>es</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>es</string>
        <string>en</string>
    </array>
    <key>CFBundleDisplayName</key>
    <string>MacPulse Widget</string>
    <key>CFBundleExecutable</key>
    <string>MacPulseWidget</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}.widget</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MacPulseWidget</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.widgetkit-extension</string>
    </dict>
</dict>
</plist>
WEOF
fi

if [[ "$CODESIGN_IDENTITY" == "-" ]]; then
    echo "→ Firmando bundle (ad-hoc)..."
    codesign --force --deep --sign - "$APP_BUNDLE"
else
    echo "→ Firmando bundle con identidad Developer ID..."
    codesign --force --deep --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$APP_BUNDLE"
fi

echo "→ Verificando integridad de firma..."
codesign --verify --deep --strict "$APP_BUNDLE"

echo "✓ Bundle generado en: $APP_BUNDLE"

if [[ "$INSTALL_TO_APPLICATIONS" == "true" ]]; then
    echo "→ Instalando en /Applications/$APP_NAME.app..."
    rm -rf "/Applications/$APP_NAME.app"
    cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
    echo "✓ Instalado en /Applications/$APP_NAME.app"
fi
