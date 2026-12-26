#!/usr/bin/env bash
# Runs the emulator tests against the Auth and Functions emulators.
# Needs the Firebase CLI, Node 22 and Flutter in PATH.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

(cd "$root/emulator/functions" && npm install --no-audit --no-fund)

cd "$root/emulator"
firebase emulators:exec --project demo-desktop-rest --only auth,functions \
  "cd '$root/packages/cloud_functions_rest' && flutter test emulator_test"
