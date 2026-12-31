#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-debug}"
APP_NAME="Tei"
APP_BUNDLE="${ROOT_DIR}/build/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

resolve_sign_identity() {
    if [[ -n "${TEI_SIGN_IDENTITY:-}" ]]; then
        echo "${TEI_SIGN_IDENTITY}"
        return
    fi

    local identities
    identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"

    if grep -q '"Tei Dev"' <<<"${identities}"; then
        echo "Tei Dev"
        return
    fi

    local apple_dev
    apple_dev="$(sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' <<<"${identities}" | head -n 1)"
    if [[ -n "${apple_dev}" ]]; then
        echo "${apple_dev}"
        return
    fi

    local dev_id
    dev_id="$(sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' <<<"${identities}" | head -n 1)"
    if [[ -n "${dev_id}" ]]; then
        echo "${dev_id}"
        return
    fi

    echo "-"
}

cd "${ROOT_DIR}"

echo "==> Building ${APP_NAME} (${CONFIG})..."
swift build -c "${CONFIG}"

BIN_PATH="$(swift build -c "${CONFIG}" --show-bin-path)/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: executable not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
cp "${ROOT_DIR}/Config/Info.plist" "${CONTENTS_DIR}/Info.plist"
if [[ -d "${ROOT_DIR}/Resources" ]]; then
    cp "${ROOT_DIR}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
    cp "${ROOT_DIR}/Resources"/StatusBarIcon*.png "${RESOURCES_DIR}/"
    if [[ -d "${ROOT_DIR}/Resources/Localizations" ]]; then
        cp -R "${ROOT_DIR}/Resources/Localizations"/*.lproj "${RESOURCES_DIR}/"
    fi
fi

SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || true)"
if [[ -n "${SDK_VERSION}" ]] && command -v vtool >/dev/null 2>&1; then
    echo "==> Stamping Mach-O SDK version (${SDK_VERSION}) for native Liquid Glass..."
    vtool -set-build-version macos 14.0 "${SDK_VERSION}" -replace -output "${MACOS_DIR}/${APP_NAME}" "${MACOS_DIR}/${APP_NAME}"
fi

SIGN_IDENTITY="$(resolve_sign_identity)"
if [[ "${SIGN_IDENTITY}" == "-" ]]; then
    if security find-identity -p codesigning 2>/dev/null | grep -q '"Tei Dev"'; then
        echo "==> WARNING: Found 'Tei Dev' in Keychain, but it is NOT trusted yet (CSSMERR_TP_NOT_TRUSTED)."
        echo "    In Keychain Access, double-click 'Tei Dev' -> Trust -> Code Signing -> Always Trust, then re-run 'make run'."
    else
        echo "==> Ad-hoc code signing (tip: create & trust a 'Tei Dev' Code Signing cert in Keychain Access to keep Screen Recording permission across rebuilds)..."
    fi
else
    echo "==> Code signing with identity: ${SIGN_IDENTITY}..."
fi

codesign --force --deep --sign "${SIGN_IDENTITY}" --entitlements "${ROOT_DIR}/Config/Tei.entitlements" "${APP_BUNDLE}"

echo "==> Done: ${APP_BUNDLE}"
