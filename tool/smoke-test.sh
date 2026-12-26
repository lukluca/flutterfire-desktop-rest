#!/usr/bin/env bash
# The packages inside a real desktop app: tool/smoke-test.sh linux|windows
# Run by tool/with-emulators.sh, on that system. EMULATOR_HOST replaces the
# address of the emulators.
set -euo pipefail

platform="$1"
cd "$(dirname "$0")/../smoke_app"
[ -d "$platform" ] || flutter create --platforms="$platform" --empty .
flutter test integration_test -d "$platform" \
  --dart-define="EMULATOR_HOST=${EMULATOR_HOST:-127.0.0.1}"
