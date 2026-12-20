#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p QA/human
swiftc -O -whole-module-optimization Anatomy.swift Model/main.swift -o QA/human/loom
QA/human/loom
