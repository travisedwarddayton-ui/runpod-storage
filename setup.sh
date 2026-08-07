#!/usr/bin/env bash
# Create the local venv holding the AWS CLI. Idempotent.
#
# The AWS CLI rather than rclone is a deliberate choice, forced by testing
# rather than preference. See README, "Why not rclone".
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ ! -x "$ROOT/.venv/bin/aws" ]; then
  python3 -m venv "$ROOT/.venv"
  "$ROOT/.venv/bin/pip" install -q --upgrade pip
  "$ROOT/.venv/bin/pip" install -q awscli
fi
"$ROOT/.venv/bin/aws" --version

for k in runpod/api-key runpod/s3-key; do
  pass "$k" >/dev/null 2>&1 || { echo "missing secret: pass $k" >&2; exit 1; }
done
echo "secrets present in pass: runpod/api-key, runpod/s3-key"
echo "ready: $ROOT/bin/rp ls vol:"
