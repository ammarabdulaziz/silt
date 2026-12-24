#!/bin/bash
# Runs the safety checks in a throwaway folder. "scan" lists what the app would show here and removes nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/core.sh
$SWIFT -I build -L build -lSiltCore Sources/SiltChecks/main.swift -o build/checks
build/checks "$@"
