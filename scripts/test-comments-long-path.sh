#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for count in 5 6 12; do
  supers=$(for ((i = 0; i < count; i++)); do printf 'crate::traits::T%s + ' "$i"; done)
  mkdir -p "$tmp/$count"
  printf '%s\n' "pub trait Long: ${supers% + } {" '    /// Documented method.' '    fn method(&self);' '}' >"$tmp/$count/lib.rs"
  python3 "$root/scripts/check-comments.py" "$tmp/$count"
  echo "PASS comments long-path ${count}"
done
