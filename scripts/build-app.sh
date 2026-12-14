#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Toki"
DIST_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

OPEN_AFTER=false
INSTALL_APPS=false

for arg in "$@"; do
    case "$arg" in
        --open) OPEN_AFTER=true ;;
        --install) INSTALL_APPS=true ;;
        *)
            echo "Unknown option: $arg"
            echo "Usage: $0 [--open] [--install]"
            exit 1
            ;;
    esac
done

mkdir -p "${DIST_DIR}"
TMP_ICNS="${DIST_DIR}/.AppIcon.icns.tmp"
TMP_ASSETS_CAR="${DIST_DIR}/.Assets.car.tmp"
echo "==> Generating AppIcon.icns, Light/Dark icons & menu bar silhouette..."
swift "${ROOT_DIR}/scripts/generate-icon.swift" \
    "${ROOT_DIR}/Resources/AppIconSourceLight.png" \
    "${ROOT_DIR}/Resources/AppIconSourceDark.png" \
    "${TMP_ICNS}" \
    "${ROOT_DIR}/Sources/RetokenApp/Resources/Icons"

# Compile native macOS 26+ Icon Composer bundle (.icon -> Assets.car with Light Sun & Dark Moon renditions)
rm -f "${TMP_ASSETS_CAR}"
if [[ -d "${ROOT_DIR}/Resources/AppIcon.icon" ]] && command -v xcrun >/dev/null 2>&1; then
    TMP_CAR_DIR="${DIST_DIR}/.actool-out.tmp"
    rm -rf "${TMP_CAR_DIR}"
    mkdir -p "${TMP_CAR_DIR}"
    if xcrun actool --compile "${TMP_CAR_DIR}" \
        --app-icon AppIcon \
        --minimum-deployment-target 14.0 \
        --platform macosx \
        --output-partial-info-plist "${TMP_CAR_DIR}/partial.plist" \
        "${ROOT_DIR}/Resources/AppIcon.icon" >/dev/null 2>&1 \
        && [[ -f "${TMP_CAR_DIR}/Assets.car" ]]; then
        echo "==> Compiled native Light/Dark Assets.car from AppIcon.icon"
        cp "${TMP_CAR_DIR}/Assets.car" "${TMP_ASSETS_CAR}"
        if [[ -f "${TMP_CAR_DIR}/AppIcon.icns" ]]; then
            cp "${TMP_CAR_DIR}/AppIcon.icns" "${TMP_ICNS}"
        fi
    elif [[ -f "${ROOT_DIR}/Resources/Assets.car" ]]; then
        echo "==> Using precompiled native Light/Dark Assets.car"
        cp "${ROOT_DIR}/Resources/Assets.car" "${TMP_ASSETS_CAR}"
    fi
    rm -rf "${TMP_CAR_DIR}"
elif [[ -f "${ROOT_DIR}/Resources/Assets.car" ]]; then
    cp "${ROOT_DIR}/Resources/Assets.car" "${TMP_ASSETS_CAR}"
fi

echo "==> Building ${APP_NAME} (release)..."
cd "${ROOT_DIR}"
EXTRA_ARGS=()
if [[ -n "${SWIFTPM_ARGS:-}" ]]; then
    read -r -a EXTRA_ARGS <<< "${SWIFTPM_ARGS}"
fi
swift build -c release --product "${APP_NAME}" "${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}"

BIN_PATH="$(swift build -c release --show-bin-path "${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}")/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: compiled binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

# SwiftPM stamps LC_BUILD_VERSION sdk=minos (14.0) by default, which forces macOS 26/27 into legacy Sonoma UI mode.
# Update the Mach-O sdk field to the active Xcode macOS SDK so native Liquid Glass switches, floating sidebars, and seamless toolbars render natively.
ACTIVE_SDK_VER="$(xcrun --show-sdk-version 2>/dev/null || echo "")"
if [[ -n "${ACTIVE_SDK_VER}" ]] && command -v vtool >/dev/null 2>&1; then
    echo "==> Stamping Mach-O SDK version ${ACTIVE_SDK_VER} (minos 14.0)..."
    vtool -set-build-version macos 14.0 "${ACTIVE_SDK_VER}" -replace -output "${MACOS_DIR}/${APP_NAME}" "${MACOS_DIR}/${APP_NAME}"
fi

cp "${ROOT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"
mv "${TMP_ICNS}" "${RESOURCES_DIR}/AppIcon.icns"
if [[ -f "${TMP_ASSETS_CAR}" ]]; then
    mv "${TMP_ASSETS_CAR}" "${RESOURCES_DIR}/Assets.car"
fi

if [[ -d "${ROOT_DIR}/Sources/RetokenApp/Resources/Icons" ]]; then
    cp -R "${ROOT_DIR}/Sources/RetokenApp/Resources/Icons" "${RESOURCES_DIR}/Icons"
fi
BIN_DIR="$(dirname "${BIN_PATH}")"
for bundle in "${BIN_DIR}"/*.bundle; do
    if [[ -d "${bundle}" ]]; then
        cp -R "${bundle}" "${RESOURCES_DIR}/"
    fi
done

if command -v codesign >/dev/null 2>&1; then
    echo "==> Ad-hoc signing ${APP_BUNDLE}..."
    codesign --force --deep --sign - "${APP_BUNDLE}" >/dev/null 2>&1 || true
fi

echo "==> Done: ${APP_BUNDLE}"

if [[ "${INSTALL_APPS}" == "true" ]]; then
    echo "==> Installing to /Applications/${APP_NAME}.app..."
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "${APP_BUNDLE}" "/Applications/${APP_NAME}.app"
    echo "==> Installed to /Applications/${APP_NAME}.app"
fi

if [[ "${OPEN_AFTER}" == "true" ]]; then
    if [[ "${INSTALL_APPS}" == "true" ]]; then
        open "/Applications/${APP_NAME}.app"
    else
        open "${APP_BUNDLE}"
    fi
fi
