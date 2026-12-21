#!/usr/bin/env bash
# Python can import these pure-Python wheels directly as zip archives.
set -euo pipefail
wheel_path=
for wheel in "$PWD"/.ci-wheels/*-none-any.whl; do
  if [ ! -f "$wheel" ]; then
    echo 'No cached pure-Python wheels found in .ci-wheels.' >&2
    exit 2
  fi
  wheel_path="${wheel_path:+$wheel_path:}$wheel"
done
export PYTHONPATH="$PWD:$wheel_path"
exec python "$@"
