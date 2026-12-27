#!/usr/bin/env bash
# The minimum Flutter version that the packages declare.
#   tool/minimum-version.sh        prints it
#   tool/minimum-version.sh test   analyzes and tests the packages with it
#
# The workspace needs a newer Flutter than the packages do, because of its lints
# and of the examples. So the packages are tested in a copy outside of it,
# without their examples. The Flutter in PATH must be the minimum version.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"

packages=("$root"/packages/*/pubspec.yaml)
minimum="$(sed -nE 's/^  flutter: ">=([0-9.]+)"$/\1/p' "${packages[@]}" | sort -u)"
declared="$({ grep -lE '^  flutter: ">=[0-9.]+"$' "${packages[@]}" || true; } | wc -l)"
if [ "$declared" -ne "${#packages[@]}" ] || [ "$(wc -l <<<"$minimum")" -ne 1 ]; then
  echo 'Every package must declare the same minimum, as flutter: ">=x.y.z"' >&2
  exit 1
fi

if [ "${1:-}" != test ]; then
  echo "$minimum"
  exit
fi

current="$(flutter --version --machine | jq -r .frameworkVersion)"
if [ "$current" != "$minimum" ]; then
  echo "The minimum is Flutter $minimum, but the one in PATH is $current" >&2
  exit 1
fi

copy="$(mktemp -d)"
trap 'rm -rf "$copy"' EXIT
cp -R "$root/packages/." "$copy"

for package in "$copy"/*/; do
  cd "$package"
  echo "== $(basename "$package"), Flutter $minimum"
  rm -rf example .dart_tool build pubspec.lock
  sed -i.bak '/^resolution: workspace$/d' pubspec.yaml
  # The version that the others need may not be on pub.dev yet.
  if [ "$(basename "$package")" != firebase_core_desktop_rest ]; then
    printf 'dependency_overrides:\n  %s:\n    path: ../%s\n' \
      firebase_core_desktop_rest firebase_core_desktop_rest \
      >pubspec_overrides.yaml
  fi
  flutter pub get
  flutter analyze
  flutter test
done
