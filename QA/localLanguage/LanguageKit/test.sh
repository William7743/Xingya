#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
nice -n 15 swiftc -O LocalLanguageWorker.swift IntegrationTest.swift -o build/IntegrationTest
nice -n 15 build/IntegrationTest
nice -n 15 clang++ -std=c++17 PermissionProbe.cpp -o build/PermissionProbe
nice -n 15 swiftc -O LocalLanguageWorker.swift PermissionTest.swift -o build/PermissionTest
nice -n 15 build/PermissionTest
