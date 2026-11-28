#!/bin/sh
# Compiles the app's question-reading code with the test runner and runs it with Apple Intelligence on this Mac.
set -e
cd "$(dirname "$0")/../.."
OUT="${TMPDIR:-/tmp}/cardsense-ai-accuracy"
swiftc -O -o "$OUT" \
  CardSense/Models/Catalog.swift CardSense/Services/PeriodMath.swift CardSense/Services/Recommender.swift \
  CardSense/Services/Assistant.swift CardSense/Services/OnDeviceAssistant.swift \
  tools/ai-accuracy/AccuracyCheck.swift tools/ai-accuracy/main.swift 2>&1 | grep -v warning || true
"$OUT" "$@"
