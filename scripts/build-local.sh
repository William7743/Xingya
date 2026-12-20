#!/bin/bash
# Build the checked-out sources against the matching macOS resource bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(cat VERSION)
app=${1:-Runtime/星芽.app}
root=$(cd "$app/Contents" && pwd)
test "$(plutil -extract CFBundleShortVersionString raw "$root/Info.plist")" = "$version"
if [ "$root" = "$PWD/星芽.app/Contents" ];then echo "Keep the reference app outside the build target." >&2;exit 2;fi
codesign --verify --strict "$root/.."
resources="$root/Resources"
graph=FlyWire/FAFB783.bin
if [ ! -f "$graph" ];then
  cp "$resources/FAFB783.bin" "$graph"
fi
shasum -a 256 -c scripts/graph.sha256
if [ ! -e Voice/Cache ];then ditto "$resources/Voice/Cache" Voice/Cache;fi
RESOURCE_DIR="$resources" VOICE_DIR="$resources/Voice" ASR_DIR="$resources/ASR" LANGUAGE_CONTENTS="$root" bash build.sh
codesign --verify --strict 星芽.app
echo "星芽 $version 已构建"
