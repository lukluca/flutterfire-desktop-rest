#!/usr/bin/env bash
# The emulator tests of the packages. Run by tool/with-emulators.sh.
set -euo pipefail

cd "$(dirname "$0")/../packages"
for package in firebase_auth_desktop_rest cloud_functions_desktop_rest \
  cloud_firestore_desktop_rest; do
  (cd "$package" && flutter test emulator_test)
done
