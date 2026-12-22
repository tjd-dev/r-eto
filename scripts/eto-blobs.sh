#!/bin/bash
# Regenerate the smiley icon and the live sprite’s launch mark.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -f "$work/render"; rmdir "$work"' EXIT
source=scripts/EtoBlobsAssets.swift
if [[ ${1:-} == --test ]]; then source=scripts/tests/EtoBlobsTests.swift; fi
swiftc src/ios/Fork/Identity/{EtoPalette,EtoBlobs}.swift "$source" -o "$work/render"
"$work/render"
