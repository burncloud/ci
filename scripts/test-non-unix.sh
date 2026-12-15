#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
run=$root/scripts/run-non-unix.sh
target=x86_64-pc-windows-gnu
check_line="non-unix: cargo check --locked --workspace --all-features --all-targets --target ${target}"

expect_ok() {
  local name=$1
  local dir=$2
  local status=0
  local out
  out=$(bash "$run" "$dir" 2>&1) || status=$?
  if [[ "$status" -ne 0 ]]; then
    echo "FAIL ${name}: 应当通过，实际 exit ${status}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -x -e "$check_line" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 缺少 cargo check 命令" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -x -e "clippy: target ${target}" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 缺少 clippy target" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  echo "PASS ${name}"
}

expect_ok fixture "$root/tests/fixture"

bad=$(mktemp -d)
mkdir -p "$bad/src" "$bad/tests"
cat >"$bad/Cargo.toml" <<'EOF'
[package]
name = "non-unix-counterexample"
version = "0.1.0"
edition = "2021"
license = "MIT OR Apache-2.0"
publish = false

[lints.rust]
unsafe_code = "forbid"
EOF
cat >"$bad/src/lib.rs" <<'EOF'
#![forbid(unsafe_code)]

#[cfg(unix)]
pub fn install_exit_signal() {}

#[must_use]
pub const fn ready() -> bool {
    true
}
EOF
cat >"$bad/tests/exit_signal.rs" <<'EOF'
use non_unix_counterexample::install_exit_signal;

#[test]
fn registers_exit_signal() {
    install_exit_signal();
}
EOF
cp "$root/rust-toolchain.toml" "$bad/rust-toolchain.toml"
cargo generate-lockfile --manifest-path "$bad/Cargo.toml" >/dev/null

if ! cargo check --locked --manifest-path "$bad/Cargo.toml" --workspace --all-features --all-targets >/dev/null 2>&1; then
  echo "FAIL counterexample-host: cfg(unix) 应当通过" >&2
  exit 1
fi
echo "PASS counterexample-host"

if ! cargo check --locked --manifest-path "$bad/Cargo.toml" --workspace --all-features --target "$target" >/dev/null 2>&1; then
  echo "FAIL counterexample-lib: 不带 --all-targets 时不应编译集成测试" >&2
  exit 1
fi
echo "PASS counterexample-lib"

bad_status=0
bad_out=$(bash "$run" "$bad" 2>&1) || bad_status=$?
if [[ "$bad_status" -eq 0 ]]; then
  echo "FAIL counterexample: 非 Unix 检查应当失败" >&2
  printf '%s\n' "$bad_out" >&2
  exit 1
fi
if ! grep -F -x -e "$check_line" >/dev/null <<<"$bad_out"; then
  echo "FAIL counterexample: 失败前应已跑带 --all-targets 的 cargo check" >&2
  printf '%s\n' "$bad_out" >&2
  exit 1
fi
if ! grep -F -e 'install_exit_signal' >/dev/null <<<"$bad_out"; then
  echo "FAIL counterexample: 失败输出应提到 install_exit_signal" >&2
  printf '%s\n' "$bad_out" >&2
  exit 1
fi
echo "PASS counterexample"

# Exercise installation without invoking the runner's real sudo or package manager.
(
  tools=$(mktemp -d)
  trap 'rm -rf "$tools"' EXIT
  cat >"$tools/sudo" <<'MOCK'
#!/bin/bash
set -eu
echo "$*" >>"$PATH/calls"
if [[ $2 == install ]]; then
  /bin/ln -sf /bin/true "$PATH/x86_64-w64-mingw32-gcc"
  /bin/ln -sf /bin/true "$PATH/x86_64-w64-mingw32-ar"
fi
MOCK
  chmod +x "$tools/sudo"
  ensure() {
    PATH="$tools" GITHUB_ACTIONS="$1" RUNNER_ENVIRONMENT="$2" RUNNER_OS=Linux \
      "$BASH" "$root/scripts/ensure-mingw.sh" >/dev/null
  }
  ensure false github-hosted
  ensure true self-hosted
  [[ ! -e "$tools/calls" ]]
  ensure true github-hosted
  ensure true github-hosted
  diff -u - "$tools/calls" <<'EXPECTED'
apt-get update
apt-get install -y --no-install-recommends gcc-mingw-w64-x86-64-posix
EXPECTED
  echo "PASS mingw-install-once"
)
