#!/bin/bash
set -e
if [ "$#" != 1 ] || [ ! -f "$1/01.wav" ] || [ ! -f "$1/02.wav" ]; then
  echo "参数应为含有 01.wav 和 02.wav 的参考目录" >&2
  exit 2
fi
folder=$(cd "$1" && pwd)
cd "$(dirname "$0")"
mkdir -p build
swiftc -D TESTING -parse-as-library Disc.swift Player.swift Audio.swift Features.swift Panels.swift Interface.swift DriveTest.swift -o build/drive-tests
build/drive-tests "$folder"
