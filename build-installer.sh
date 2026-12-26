#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# Windows candidate only. The installer source must be immutable and the SDK
# payload verified before any executable is built. Use Git Bash, not WSL.
INSTALLER_SHA=b1b86ea28d0492a01f692413f6685995324d4f87
if [[ $# -ne 0 ]]; then
    echo 'Use version.txt from the verified SDK; no version override or destructive clean.' >&2
    exit 1
fi
command -v powershell >/dev/null || { echo 'Run in native Windows Git Bash' >&2; exit 1; }
python3 scripts/sdk_artifacts.py verify
VERSION=$(tr -d '[:space:]' < version.txt)
WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/ege-installer.XXXXXXXX")
trap 'rm -rf "$WORK_DIR"' EXIT
python3 scripts/sdk_artifacts.py stage-windows --output "$WORK_DIR/sdk"
git clone --no-checkout https://github.com/x-ege/ege-installer.git "$WORK_DIR/installer"
git -C "$WORK_DIR/installer" checkout --detach "$INSTALLER_SHA"
[[ $(git -C "$WORK_DIR/installer" rev-parse HEAD) == "$INSTALLER_SHA" ]]
mkdir -p dist
OUT="dist/ege-installer-${VERSION}.exe"
[[ ! -e "$OUT" ]] || { echo "Output already exists: $OUT" >&2; exit 1; }
powershell -NoProfile -File "$(cygpath -w "$WORK_DIR/installer/scripts/build.ps1")" \
    -XegeLibsPath "$(cygpath -w "$WORK_DIR/sdk")" -Version "$VERSION" -ProductVersion "$VERSION.0"
cp "$WORK_DIR/installer/dist/ege-installer-${VERSION}.exe" "$OUT"
printf 'Unsigned Windows release candidate: %s\n' "$OUT"
