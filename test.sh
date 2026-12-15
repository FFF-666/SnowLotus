#!/bin/bash
set -e
cd "$(dirname "$0")"
mkdir -p build
swiftc -D TESTING -parse-as-library Disc.swift Player.swift Audio.swift Features.swift Panels.swift Interface.swift Tests.swift -o build/tests
build/tests "$@"
