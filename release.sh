#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# Candidate archive build only; no git tag, push, release or deployment.
if [[ $# -ne 0 ]]; then
    echo 'First import the pinned verified artifact with update-libs.sh; run release.sh without options.' >&2
    exit 1
fi
python3 scripts/sdk_artifacts.py verify
if [[ -n $(git status --porcelain) ]]; then
    echo 'Commit reviewed changes before packaging; SDK worktree must be clean.' >&2
    exit 1
fi
VERSION=$(tr -d '[:space:]' < version.txt)
DIR="ege-${VERSION}"
if [[ -e "$DIR" || -e "$DIR.zip" || -e "$DIR.7z" || -e "$DIR.SHA256SUMS" ]]; then
    echo 'Existing candidate output found; use a fresh checkout or archive the old output.' >&2
    exit 1
fi
mkdir "$DIR"
cp -R cmake include lib demo man doc .vscode "$DIR/"
cp CMakeLists.txt README.md CHANGELOG.md version.txt source-commit.txt source-submodules.txt artifact-provenance.json egelogo.jpg "$DIR/"
if [[ -f component-provenance.json ]]; then cp component-provenance.json "$DIR/"; fi
cp README.md "$DIR/说明.txt"
mkdir -p "$DIR/scripts" "$DIR/tests"
cp scripts/sdk_artifacts.py "$DIR/scripts/"
cp -R tests/consumer "$DIR/tests/"
# GitHub runners and Git Bash both provide Python; ZIP is always emitted.
python3 - "$DIR" <<'PY'
import pathlib, sys, zipfile
root=pathlib.Path(sys.argv[1])
with zipfile.ZipFile(pathlib.Path(str(root)+'.zip'),'x',compression=zipfile.ZIP_DEFLATED,compresslevel=9) as z:
    for p in sorted(root.rglob('*')):
        if p.is_file(): z.write(p,p.as_posix())
PY
if command -v 7z >/dev/null; then
    7z a -t7z -mx=9 "$DIR.7z" "$DIR"
elif command -v 7za >/dev/null; then
    7za a -t7z -mx=9 "$DIR.7z" "$DIR"
fi
python3 - "$DIR" <<'PY'
import hashlib,pathlib,sys
root=pathlib.Path(sys.argv[1]); dest=pathlib.Path(str(root)+'.SHA256SUMS')
with dest.open('x') as f:
    for ext in ('.zip','.7z'):
        p=pathlib.Path(str(root)+ext)
        if p.exists(): f.write(f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.name}\n')
PY
printf 'Candidate archives prepared locally: %s.zip (optional .7z) and SHA256SUMS\n' "$DIR"
