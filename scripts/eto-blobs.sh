#!/bin/bash
# Regenerate the Icon Composer layers and launch mark from the live sprite.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/render"; rmdir "$work"' EXIT
source=scripts/EtoBlobsAssets.swift
if [[ ${1:-} == --test ]]; then source=scripts/tests/EtoBlobsTests.swift; fi
swiftc src/ios/Fork/Identity/{EtoPalette,EtoBlobs}.swift "$source" -o "$work/render"
"$work/render"
