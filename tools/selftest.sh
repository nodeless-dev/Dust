#!/bin/zsh
set -eu
cd "${0:A:h:h}"
swift test --scratch-path ~/Library/Developer/Dust/build
tools/grid-lint.sh
codesign --verify --strict --deep ~/Applications/Dust.app
