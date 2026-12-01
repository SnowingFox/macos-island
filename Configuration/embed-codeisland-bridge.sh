#!/bin/bash
# Builds CodeIsland's hook bridge (Packages/CodeIslandKit, product
# `codeisland-bridge`) and embeds it at Contents/Helpers/codeisland-bridge,
# where ConfigInstaller copies it from into ~/.codeisland/.
# Run from the boringNotch target's "Embed CodeIsland Bridge" build phase.
set -euo pipefail

PACKAGE_DIR="${SRCROOT}/Packages/CodeIslandKit"
SCRATCH="${OBJROOT}/CodeIslandBridgeSPM"
HELPERS_DIR="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Helpers"

if [ "${CONFIGURATION}" = "Release" ]; then SPM_CONFIG=release; else SPM_CONFIG=debug; fi

# Xcode's build environment (SDKROOT, ARCHS, toolchain flags...) confuses a
# nested SwiftPM build; run it with a clean environment.
ARCH_FLAGS=()
for arch in ${ARCHS}; do ARCH_FLAGS+=(--arch "$arch"); done

env -i \
    PATH="/usr/bin:/bin:/usr/sbin:/sbin" \
    HOME="${HOME}" \
    DEVELOPER_DIR="${DEVELOPER_DIR}" \
    /usr/bin/xcrun swift build \
        --package-path "${PACKAGE_DIR}" \
        --scratch-path "${SCRATCH}" \
        -c "${SPM_CONFIG}" \
        "${ARCH_FLAGS[@]}" \
        --product codeisland-bridge

BIN_DIR=$(env -i PATH="/usr/bin:/bin" HOME="${HOME}" DEVELOPER_DIR="${DEVELOPER_DIR}" \
    /usr/bin/xcrun swift build --package-path "${PACKAGE_DIR}" --scratch-path "${SCRATCH}" \
    -c "${SPM_CONFIG}" "${ARCH_FLAGS[@]}" --show-bin-path)

mkdir -p "${HELPERS_DIR}"
ditto "${BIN_DIR}/codeisland-bridge" "${HELPERS_DIR}/codeisland-bridge"

IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:-}"
if [ -z "${IDENTITY}" ]; then IDENTITY="-"; fi
/usr/bin/codesign --force --options runtime --timestamp=none \
    --sign "${IDENTITY}" "${HELPERS_DIR}/codeisland-bridge"
