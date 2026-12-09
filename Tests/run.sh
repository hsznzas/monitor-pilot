#!/bin/zsh
# Runs the plain-Swift tests (no Xcode needed). These also run on Linux.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
cp Tests/SleepRulesTests.swift build/main.swift
swiftc Sources/SleepRules.swift build/main.swift -o build/sleep-rules-tests
build/sleep-rules-tests
cp Tests/ScheduleRulesTests.swift build/main.swift
swiftc Sources/ScheduleRules.swift build/main.swift -o build/schedule-rules-tests
build/schedule-rules-tests
cp Tests/WarmthRulesTests.swift build/main.swift
swiftc Sources/WarmthRules.swift build/main.swift -o build/warmth-rules-tests
build/warmth-rules-tests
