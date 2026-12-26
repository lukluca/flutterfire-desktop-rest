#!/usr/bin/env bash
# The emulator tests of cloud_functions_desktop_rest. Run by tool/with-emulators.sh.
set -euo pipefail

cd "$(dirname "$0")/../packages/cloud_functions_desktop_rest"
flutter test emulator_test
