#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
d=QA/jaw45
mkdir -p "$d"/{run,model/Model,model/Skin}
cp -c Galaxy.png "$d"/run/
swiftc {Art,Motion,Rig,Blade,Anatomy,Animate,HumanHand,UpperLimbs,Cosmos,OralCavity}.swift "$d/main.swift" -o "$d/run/portrait"
