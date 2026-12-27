#!/usr/bin/env bash
# The tests with a real keyring, on Linux. They have their own D-Bus session and
# home directory, so the keyring of the user is not touched.
# Needs dbus-run-session and gnome-keyring-daemon in PATH.
set -euo pipefail

cd "$(dirname "$0")/../packages/firebase_auth_desktop_rest"
home="$(mktemp -d)"
trap 'rm -rf "$home"' EXIT
mkdir -m 700 "$home/runtime"

# The variables are for the keyring; Flutter keeps the home of the user.
export KEYRING_HOME="$home"
dbus-run-session -- bash -euo pipefail -c '
  printf password | env HOME="$KEYRING_HOME" XDG_DATA_HOME="$KEYRING_HOME/data" \
    XDG_RUNTIME_DIR="$KEYRING_HOME/runtime" \
    gnome-keyring-daemon --unlock --components=secrets >/dev/null
  flutter test keyring_test
'
