#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: run-non-unix.sh WORKDIR" >&2
  exit 2
fi

wd=$1
target=x86_64-pc-windows-gnu
if [[ ! -d "$wd" ]]; then
  echo "non-unix: 目录不存在: ${wd}" >&2
  exit 1
fi
wd=$(cd "$wd" && pwd)
if [[ ! -f "$wd/Cargo.toml" ]]; then
  echo "non-unix: ${wd} 下没有 Cargo.toml。" >&2
  exit 1
fi

here=$(cd "$(dirname "$0")" && pwd)
cd "$wd"
if ! rustup target list --installed | grep -Fxq "$target"; then
  rustup target add "$target"
fi
bash "$here/ensure-mingw.sh"
echo "non-unix: cargo check --locked --workspace --all-features --all-targets --target ${target}"
cargo check --locked --workspace --all-features --all-targets --target "$target"
bash "$here/run-clippy.sh" "$wd" "$target"
