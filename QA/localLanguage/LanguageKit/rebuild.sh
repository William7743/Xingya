#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
shasum -a 256 -c SHA256SUMS
# Extract only the pinned, unmodified upstream archive. No package installation or download.
tar -xzf vendor/llama-b6000.tar.gz -C vendor
nice -n 15 cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
nice -n 15 cmake --build build --target XingyaLanguage -j 2
cp build/XingyaLanguage Contents/MacOS/XingyaLanguage
chmod 755 Contents/MacOS/XingyaLanguage
