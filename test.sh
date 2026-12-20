#!/bin/zsh
set -eu
cd "$(dirname "$0")"
mkdir -p build/module-cache
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path build/module-cache)
geometry=(Sources/{Keyboard,Camera,AutoLayout,PhraseFit}.swift)
keyboard=($geometry Sources/{Prediction,Intent,Motion,TimedMotion,Impact,Output,Controller}.swift)
swiftc $flags -Onone $keyboard Tests/CoreTest.swift -o build/core-tests
build/core-tests
swiftc $flags Sources/{Camera,Keyboard,AutoLayout}.swift Tests/LayoutTest.swift -o build/layout-tests
build/layout-tests
swiftc $flags $geometry Tests/PhraseFitTest.swift -o build/phrase-fit-tests
build/phrase-fit-tests
swiftc $flags $keyboard Tests/SessionLockTest.swift -o build/session-lock-tests
build/session-lock-tests
swiftc $flags $keyboard Tests/DeskSessionTest.swift -o build/desk-session-tests
build/desk-session-tests "$PWD/Resources"
swiftc $flags $keyboard Tests/IntentWindowTest.swift -o build/window-tests
build/window-tests "$PWD/Resources"
swiftc $flags Sources/{Camera,Keyboard,Motion,TimedMotion}.swift Tests/MotionTest.swift -o build/motion-tests
build/motion-tests
swiftc $flags -O Sources/Impact.swift Tests/ImpactTest.swift -o build/audio-tests
build/audio-tests
swiftc $flags -O -whole-module-optimization $keyboard Tests/Holdout.swift -o build/holdout
build/holdout "$PWD/Resources" "$@"

swiftc $flags -O -whole-module-optimization $keyboard Tests/DriftTest.swift -o build/drift
build/drift "$PWD/Resources"

swiftc $flags -O -whole-module-optimization $keyboard Tests/IntentReplayTest.swift -o build/intent-replay
build/intent-replay "$PWD/Resources"
if [[ "${1:-}" == --repeat ]]; then
  build/intent-replay "$PWD/Resources" --light
fi
