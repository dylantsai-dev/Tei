#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

APP_NAME="Tei"
APP_BUNDLE="${ROOT_DIR}/build/${APP_NAME}.app"
DIST_DIR="${ROOT_DIR}/build/dist"
STAGING_DIR="${ROOT_DIR}/build/dmg-staging"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${ROOT_DIR}/Config/Info.plist")"
ARCH="$(uname -m)"

echo "==> Building Release ${APP_NAME}.app v${VERSION} (${ARCH})..."
chmod +x "${ROOT_DIR}/scripts/bundle.sh"
"${ROOT_DIR}/scripts/bundle.sh" release

echo "==> Verifying code signature & binary architecture..."
codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"
file "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

rm -rf "${DIST_DIR}" "${STAGING_DIR}"
mkdir -p "${DIST_DIR}" "${STAGING_DIR}"

ZIP_NAME="${APP_NAME}-${VERSION}-${ARCH}.zip"
DMG_NAME="${APP_NAME}-${VERSION}-${ARCH}.dmg"
ZIP_PATH="${DIST_DIR}/${ZIP_NAME}"
DMG_PATH="${DIST_DIR}/${DMG_NAME}"
SHA_PATH="${DIST_DIR}/SHA256SUMS.txt"

echo "==> Creating macOS ZIP archive: ${ZIP_NAME}..."
ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

echo "==> Creating macOS DMG installer: ${DMG_NAME}..."
cp -R "${APP_BUNDLE}" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"
hdiutil create \
    -volname "${APP_NAME} ${VERSION}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "${DMG_PATH}"

rm -rf "${STAGING_DIR}"

echo "==> Generating SHA-256 checksums..."
(
    cd "${DIST_DIR}"
    shasum -a 256 "${DMG_NAME}" "${ZIP_NAME}" > "${SHA_PATH}"
)

echo "==> Release artifacts ready in ${DIST_DIR}:"
ls -lh "${DIST_DIR}"
cat "${SHA_PATH}"
