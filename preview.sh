#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p build/module-cache
swiftc -module-cache-path build/module-cache -swift-version 5 -target "$(uname -m)-apple-macosx14.0" Sources/{Keyboard,Prediction,Intent,AutoLayout,PhraseFit,Camera,Output,Controller,Impact,Motion,TimedMotion,Window,Surface}.swift Tests/Preview.swift -o build/preview
