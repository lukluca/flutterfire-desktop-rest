#!/usr/bin/env bash
# Runs a command with the Auth and Functions emulators up:
#   tool/with-emulators.sh <command> [arguments]
# Needs the Firebase CLI and Node 22 in PATH.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

(cd "$root/emulator/functions" && npm ci --no-audit --no-fund)

cd "$root/emulator"
firebase emulators:exec --project demo-desktop-rest --only auth,functions "$*"
