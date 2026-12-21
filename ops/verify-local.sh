#!/usr/bin/env bash
set -eu
python3 -m unittest discover -s tests -v
python3 tests/local.py
bash ops/check.sh
