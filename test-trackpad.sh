#!/bin/zsh
# Synthetic hand sequences and a Quartz event recorder. No devices or input permissions.
set -eu
cd "${0:A:h}"
mkdir -p build/trackpad-cache
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path build/trackpad-cache)
sources=(Sources/{Keyboard,Camera,Output,TrackpadMotion,TrackpadOutput,TrackpadController}.swift)
for suite in Motion Precision Output Controller; do
  swiftc $flags $sources "Tests/Trackpad${suite}Test.swift" -o "build/trackpad-$suite"
  "build/trackpad-$suite"
done
