#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
dart run pigeon --input pigeons/cyan_bridge.dart
dart format lib/src/generated/cyan_bridge.g.dart
