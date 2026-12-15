#!/usr/bin/env bash
set -euo pipefail

if [[ ${GITHUB_ACTIONS:-} != true || ${RUNNER_ENVIRONMENT:-} != github-hosted || ${RUNNER_OS:-} != Linux ]]; then
  exit 0
fi

# cargo check still runs build scripts that compile native code for the target.
if ! command -v x86_64-w64-mingw32-gcc >/dev/null || ! command -v x86_64-w64-mingw32-ar >/dev/null; then
  sudo apt-get update
  sudo apt-get install -y --no-install-recommends gcc-mingw-w64-x86-64-posix
  command -v x86_64-w64-mingw32-gcc
  command -v x86_64-w64-mingw32-ar
fi
