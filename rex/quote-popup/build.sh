#!/usr/bin/env bash
# Build the rex-quote-popup helper into rex/bin (git-ignored).
set -o errexit -o pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
out="$here/../bin/rex-quote-popup"
mkdir -p "$(dirname "$out")"
swiftc -O -o "$out" "$here/QuotePopup.swift"
echo "built $out"
