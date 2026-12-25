#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# Explicitly supply a local merged core ZIP, its independently verified SHA-256
# and the exact source commit. Never download latestSuccessfulBuild or reuse a
# cache silently. This replaces the imported payload only after validation.
exec python3 scripts/sdk_artifacts.py import "$@"
