#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# Local archive build only; no git tag, push, release or deployment.
MODE=candidate
if [[ $# -eq 1 && "$1" == --formal ]]; then
    MODE=formal
elif [[ $# -ne 0 ]]; then
    echo 'Use release.sh for candidates or release.sh --formal after a verified official import.' >&2
    exit 1
fi
if [[ -n $(git status --porcelain) ]]; then
    echo 'Commit reviewed changes before packaging; SDK worktree must be clean.' >&2
    exit 1
fi
python3 scripts/sdk_artifacts.py verify "--$MODE"
VERSION=$(tr -d '[:space:]' < version.txt)
DIR="ege-${VERSION}"
if [[ -e "$DIR" || -e "$DIR.zip" || -e "$DIR.7z" || -e "$DIR.SHA256SUMS" ]]; then
    echo 'Existing archive output found; use a fresh checkout or archive the old output.' >&2
    exit 1
fi
mkdir "$DIR"
cp -R cmake include lib demo man doc .vscode licenses source "$DIR/"
cp CMakeLists.txt README.md CHANGELOG.md version.txt source-commit.txt source-submodules.txt artifact-provenance.json LICENSE THIRD_PARTY_NOTICES.md egelogo.jpg "$DIR/"
if [[ -f component-provenance.json ]]; then cp component-provenance.json "$DIR/"; fi
cp 说明.txt "$DIR/说明.txt"
# Retain the SDK revision and installer pin, separately from imported core
# component provenance. Archive preparation does not approve publication.
python3 - "$DIR" "$(git rev-parse HEAD)" "$MODE" <<'METADATA'
import json, pathlib, re, sys
root=pathlib.Path(sys.argv[1]); sdk_commit=sys.argv[2]; formal=sys.argv[3]=="formal"
installer=re.search(r'^INSTALLER_SHA=([0-9a-f]{40})$', pathlib.Path("build-installer.sh").read_text(), re.M)
workflow=pathlib.Path(".github/workflows/release.yml").read_text()
if not installer or workflow.count(installer.group(1)) != 2:
    raise SystemExit("Installer pin mismatch between build script and workflow")
provenance=json.loads((root/"artifact-provenance.json").read_text())
info={"candidate_only":not formal, "version":provenance["version"],
      "sdk_commit":sdk_commit,"source_commit":provenance["source_commit"],
      "source_archive_sha256":provenance["archive_sha256"],
      "installer_commit":installer.group(1)}
if formal:
    info.update(source_tag=provenance["source_tag"], official_run_id=provenance["official_run_id"])
(root/"sdk-build-info.json").write_text(json.dumps(info,sort_keys=True,indent=2)+"\n")
METADATA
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
printf '%s archives prepared locally: %s.zip (optional .7z) and SHA256SUMS\n' "$MODE" "$DIR"
