#!/bin/bash
set -eu
cd "$(dirname "$0")"
exe="${1:-../../星芽.app/Contents/MacOS/XingyaLive}"
"$exe" --verify-ear -portraitMode NO -noWings NO
