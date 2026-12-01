#!/bin/sh
# Builds the benchmark CLI from the app's own ReceiptReader.swift, so the numbers match the app.
set -e
cd "$(dirname "$0")"
swiftc -O ../StrukScan/Services/ReceiptReader.swift legacy_parser.swift main.swift -o .bench
./.bench "$@"
