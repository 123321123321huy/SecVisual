#!/bin/sh
set -eu
cd "$(dirname "$0")"
mkdir -p build
clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation -framework CoreGraphics \
  Research/VirtualDisplayGate.m -o build/VirtualDisplayGate
swiftc Research/WindowMoveCheck.swift -o build/WindowMoveCheck
echo "Built build/VirtualDisplayGate and build/WindowMoveCheck"
