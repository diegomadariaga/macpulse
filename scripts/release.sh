#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="MacPulse"
DIST_DIR="$ROOT_DIR/dist"
BUILD_DIR="$ROOT_DIR/build"
DMG_NAME="${APP_NAME}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"
SHA_PATH="${DMG_PATH}.sha256"
ZIP_NAME="${APP_NAME}.zip"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"
ZIP_SHA_PATH="${ZIP_PATH}.sha256"
DMG_SIG_PATH="${DMG_PATH}.sig"
ZIP_SIG_PATH="${ZIP_PATH}.sig"
CASK_PATH="$DIST_DIR/macpulse.rb"

CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
ED25519_PRIVATE_KEY="${ED25519_PRIVATE_KEY:-}"
NOTARYTOOL_KEYCHAIN_PROFILE="${NOTARYTOOL_KEYCHAIN_PROFILE:-}"
APPLE_ID="${APPLE_ID:-}"
APPLE_TEAM_ID="${APPLE_TEAM_ID:-}"
APPLE_APP_SPECIFIC_PASSWORD="${APPLE_APP_SPECIFIC_PASSWORD:-}"

DRY_RUN=false
SKIP_TESTS=false
VERSION=""

usage() {
    cat <<EOF
Uso: $0 <version> [--dry-run] [--skip-tests]

Ejemplos:
  $0 1.0.0 --dry-run    Compila, corre tests y genera dist/${DMG_NAME} sin publicar
  $0 1.0.0              Compila, genera dist/${DMG_NAME}, crea tag v1.0.0 y publica Release en GitHub

Opciones:
  --dry-run      Ejecuta todo el empaquetado local sin crear tags ni publicar en GitHub
  --skip-tests   Omite ./scripts/run_tests.sh
  -h, --help     Muestra esta ayuda
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --skip-tests)
            SKIP_TESTS=true
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "Error: opción desconocida '$1'" >&2
            usage
            exit 1
            ;;
        *)
            if [[ -z "$VERSION" ]]; then
                VERSION="${1#v}"
            else
                echo "Error: argumento inesperado '$1'" >&2
                usage
                exit 1
            fi
            shift
            ;;
    esac
done

if [[ -z "$VERSION" ]]; then
    echo "Error: debes especificar una versión (ej. 1.0.0)." >&2
    usage
    exit 1
fi

if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
    echo "Error: versión inválida '$VERSION'. Usa formato SemVer (ej. 1.0.0 o 1.0.0-beta.1)." >&2
    exit 1
fi

TAG="v${VERSION}"
cd "$ROOT_DIR"

echo "==> Preparando release ${TAG} (dry-run: ${DRY_RUN})"

if [[ "$DRY_RUN" == "false" ]]; then
    if ! command -v gh >/dev/null 2>&1; then
        echo "Error: GitHub CLI (gh) no está instalado. Instálalo con 'brew install gh'." >&2
        exit 1
    fi

    if ! gh auth status >/dev/null 2>&1; then
        echo "Error: no hay sesión activa en gh. Ejecuta 'gh auth login'." >&2
        exit 1
    fi

    if [[ -n "$(git status --porcelain)" ]]; then
        echo "Error: el repositorio tiene cambios sin commitear. Haz commit o stash antes de publicar." >&2
        exit 1
    fi

    if git rev-parse "$TAG" >/dev/null 2>&1; then
        echo "Error: el tag '${TAG}' ya existe localmente." >&2
        exit 1
    fi

    if gh release view "$TAG" >/dev/null 2>&1; then
        echo "Error: el release '${TAG}' ya existe en GitHub." >&2
        exit 1
    fi
fi

if [[ "$SKIP_TESTS" == "false" ]]; then
    echo "==> Ejecutando pruebas..."
    "$ROOT_DIR/scripts/run_tests.sh"
else
    echo "==> Omitiendo pruebas (--skip-tests)"
fi

echo "==> Compilando ${APP_NAME}.app (v${VERSION})..."
"$ROOT_DIR/scripts/build_app.sh" --version "$VERSION"

APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
if [[ ! -d "$APP_BUNDLE" ]]; then
    echo "Error: no se encontró $APP_BUNDLE tras compilar." >&2
    exit 1
fi

echo "==> Empaquetando ${DMG_NAME} y ${ZIP_NAME}..."
mkdir -p "$DIST_DIR"
rm -f "$DMG_PATH" "$SHA_PATH" "$ZIP_PATH" "$ZIP_SHA_PATH" "$DMG_SIG_PATH" "$ZIP_SIG_PATH" "$CASK_PATH"

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/macpulse-dmg.XXXXXX")"
NOTES_FILE=""
trap 'rm -rf "$STAGING_DIR" ${NOTES_FILE:+"$NOTES_FILE"}' EXIT

CAN_NOTARIZE=false
if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
    if [[ -n "$NOTARYTOOL_KEYCHAIN_PROFILE" ]]; then
        CAN_NOTARIZE=true
    elif [[ -n "$APPLE_ID" && -n "$APPLE_TEAM_ID" && -n "$APPLE_APP_SPECIFIC_PASSWORD" ]]; then
        CAN_NOTARIZE=true
    fi
fi

notarize_file() {
    local target="$1"
    if [[ -n "$NOTARYTOOL_KEYCHAIN_PROFILE" ]]; then
        xcrun notarytool submit "$target" \
            --keychain-profile "$NOTARYTOOL_KEYCHAIN_PROFILE" \
            --wait
    else
        xcrun notarytool submit "$target" \
            --apple-id "$APPLE_ID" \
            --team-id "$APPLE_TEAM_ID" \
            --password "$APPLE_APP_SPECIFIC_PASSWORD" \
            --wait
    fi
}

if [[ "$CAN_NOTARIZE" == "true" ]]; then
    echo "==> Notarizando ${APP_NAME}.app con Apple..."
    APP_NOTARY_ZIP="$STAGING_DIR/${APP_NAME}-notary.zip"
    ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$APP_NOTARY_ZIP"
    notarize_file "$APP_NOTARY_ZIP"
    xcrun stapler staple "$APP_BUNDLE"
    rm -f "$APP_NOTARY_ZIP"
fi

cp -R "$APP_BUNDLE" "$STAGING_DIR/${APP_NAME}.app"
ln -s /Applications "$STAGING_DIR/Applications"

hdiutil create \
    -volname "${APP_NAME} ${VERSION}" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null

if [[ "$CAN_NOTARIZE" == "true" ]]; then
    echo "==> Notarizando ${DMG_NAME} con Apple..."
    notarize_file "$DMG_PATH"
    xcrun stapler staple "$DMG_PATH"
fi

SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
printf "%s  %s\n" "$SHA256" "$DMG_NAME" > "$SHA_PATH"

# Empaquetar también .zip para auto-actualizaciones rápidas desde la app
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
ZIP_SHA256="$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')"
printf "%s  %s\n" "$ZIP_SHA256" "$ZIP_NAME" > "$ZIP_SHA_PATH"

RELEASE_ASSETS=("$DMG_PATH" "$SHA_PATH" "$ZIP_PATH" "$ZIP_SHA_PATH")

if [[ -n "$ED25519_PRIVATE_KEY" ]]; then
    echo "==> Firmando artefactos con Ed25519..."
    swift "$ROOT_DIR/scripts/ed25519_sign.swift" sign "$DMG_PATH" "$DMG_SIG_PATH"
    swift "$ROOT_DIR/scripts/ed25519_sign.swift" sign "$ZIP_PATH" "$ZIP_SIG_PATH"
    RELEASE_ASSETS+=("$DMG_SIG_PATH" "$ZIP_SIG_PATH")
    echo "✓ Firmas Ed25519 generadas: $DMG_SIG_PATH, $ZIP_SIG_PATH"
fi

POSTFLIGHT_BLOCK=""
if [[ "$CODESIGN_IDENTITY" == "-" ]]; then
    POSTFLIGHT_BLOCK='
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/MacPulse.app"],
                   sudo: false
  end
'
fi

cat > "$CASK_PATH" <<EOF
cask "macpulse" do
  version "${VERSION}"
  sha256 "${SHA256}"

  url "https://github.com/diegomadariaga/macpulse/releases/download/v#{version}/MacPulse.dmg"
  name "MacPulse"
  desc "Lightweight native macOS system monitor for Apple Silicon in the menu bar"
  homepage "https://github.com/diegomadariaga/macpulse"

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "MacPulse.app"
${POSTFLIGHT_BLOCK}
  zap trash: [
    "~/Library/LaunchAgents/com.diegomadariaga.macpulse.plist",
    "~/Library/Preferences/com.diegomadariaga.macpulse.plist",
    "~/Library/Application Support/MacPulse",
  ]
end
EOF

RELEASE_ASSETS+=("$CASK_PATH")

echo "✓ DMG generado:  $DMG_PATH"
echo "✓ SHA-256 DMG:   $SHA256"
echo "✓ ZIP generado:  $ZIP_PATH"
echo "✓ SHA-256 ZIP:   $ZIP_SHA256"
echo "✓ Cask generado: $CASK_PATH"

if [[ "$DRY_RUN" == "true" ]]; then
    echo "==> Dry-run completado. No se crearon tags ni se publicó en GitHub."
    exit 0
fi

echo "==> Creando y subiendo tag ${TAG}..."
git tag -a "$TAG" -m "Release ${TAG}"
git push origin "$TAG"

NOTES_FILE="$(mktemp "${TMPDIR:-/tmp}/macpulse-notes.XXXXXX")"

cat > "$NOTES_FILE" <<EOF
## Installation

1. Download **${DMG_NAME}** below.
2. Open the DMG and drag **${APP_NAME}.app** into **Applications**.
3. Since ${APP_NAME} is currently ad-hoc signed (not Apple-notarized), clear the quarantine attribute before opening it for the first time:

\`\`\`bash
xattr -cr /Applications/${APP_NAME}.app
\`\`\`

### Checksums (SHA-256)
\`\`\`
${SHA256}  ${DMG_NAME}
${ZIP_SHA256}  ${ZIP_NAME}
\`\`\`
EOF

echo "==> Publicando release ${TAG} en GitHub..."
gh release create "$TAG" "${RELEASE_ASSETS[@]}" \
    --title "${APP_NAME} ${TAG}" \
    --notes-file "$NOTES_FILE" \
    --generate-notes

echo "✓ Release ${TAG} publicado correctamente."
