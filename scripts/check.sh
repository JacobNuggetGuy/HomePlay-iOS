#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -frontend -parse src/*.swift
swiftc -parse-as-library src/Core.swift src/Catalog.swift Tests/Checks.swift -o .build/checks
.build/checks
python3 Tests/configuration.py
