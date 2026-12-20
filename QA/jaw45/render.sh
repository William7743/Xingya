#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
d=QA/jaw45
label=$1;shift
if [ "$label" = "base" ]; then
 cp -c "$d"/base/{Xingya.skin,Surface.png} "$d"/run/
elif [ "$label" = "live" ];then
 cp -c Skin/{Xingya.skin,Surface.png} "$d"/run/
else
 swiftc -O -whole-module-optimization Anatomy.swift "$d/model/Model/main.swift" -o "$d/model/loom"
 (cd "$d/model"; ./loom >"$label.log")
 cp -c "$d"/model/Skin/{Xingya.skin,Surface.png} "$d"/run/
fi
"$d/run/portrait" "$label" "$@"
