#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
check=$root/scripts/check-rustfmt-skip.py

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

case_dir() {
  local name=$1
  local dir="${tmp}/${name}"
  mkdir -p "$dir"
  printf '%s\n' "$dir"
}

expect_ok() {
  local name=$1
  local dir=$2
  local status=0
  local out
  out=$(python3 "$check" "$dir" 2>&1) || status=$?
  if [[ "$status" -ne 0 ]]; then
    echo "FAIL ${name}: 应当通过，实际 exit ${status}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -x -e 'rustfmt-skip: 已检查 1 个 Rust 文件。' >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 缺少通过说明" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  echo "PASS ${name}"
}

expect_fail() {
  local name=$1
  local dir=$2
  local needle=$3
  shift 3
  local status=0
  local out
  local other
  out=$(python3 "$check" "$dir" 2>&1) || status=$?
  if [[ "$status" -eq 0 ]]; then
    echo "FAIL ${name}: 应当失败" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -e "$needle" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 输出没有 ${needle}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  for other in "$@"; do
    if ! grep -F -e "$other" >/dev/null <<<"$out"; then
      echo "FAIL ${name}: 输出没有 ${other}" >&2
      printf '%s\n' "$out" >&2
      exit 1
    fi
  done
  echo "PASS ${name}"
}

plain=$(case_dir plain)
cat >"$plain/lib.rs" <<'EOF'
pub fn add(left: i32, right: i32) -> i32 {
    left + right
}
EOF
expect_ok plain "$plain"

identifiers=$(case_dir identifiers)
cat >"$identifiers/lib.rs" <<'EOF'
pub fn value() -> i32 {
    let rustfmt = 1;
    let skip = 2;
    rustfmt + skip
}
EOF
expect_ok identifiers "$identifiers"

text=$(case_dir text)
cat >"$text/lib.rs" <<'EOF'
pub fn cooked() -> &'static str {
    "#[rustfmt::skip]"
}

pub fn raw() -> &'static str {
    r#"#![rustfmt::skip]"#
}

pub fn commented() -> i32 {
    // #[rustfmt::skip]
    1
}
EOF
expect_ok text "$text"

outer=$(case_dir outer)
printf '%s\n' '#[rustfmt::skip]' 'pub struct Outer;' >"$outer/lib.rs"
expect_fail outer "$outer" 'lib.rs:1:' 'rustfmt::skip'

inner=$(case_dir inner)
printf '%s\n' '#![rustfmt::skip]' '' 'pub fn value() {}' >"$inner/lib.rs"
expect_fail inner "$inner" 'lib.rs:1:' 'rustfmt::skip'

outer_space=$(case_dir outer_space)
printf '%s\n' '#[ rustfmt :: skip ]' 'pub struct Spaced;' >"$outer_space/lib.rs"
expect_fail outer-space "$outer_space" 'lib.rs:1:' 'rustfmt::skip'

inner_space=$(case_dir inner_space)
printf '%s\n' '#! [ rustfmt :: skip ]' '' 'pub fn value() {}' >"$inner_space/lib.rs"
expect_fail inner-space "$inner_space" 'lib.rs:1:' 'rustfmt::skip'

cfg_attr=$(case_dir cfg_attr)
printf '%s\n' '#[cfg_attr(unix, rustfmt::skip)]' 'pub struct Conditional;' >"$cfg_attr/lib.rs"
expect_fail cfg-attr "$cfg_attr" 'lib.rs:1:' 'rustfmt::skip'

commented=$(case_dir commented)
printf '%s\n' '#[rustfmt :: /* keep */ skip]' 'pub struct Commented;' >"$commented/lib.rs"
expect_fail commented "$commented" 'lib.rs:1:' 'rustfmt::skip'

nested=$(case_dir nested)
mkdir -p "$nested/src"
printf '%s\n' 'pub fn value() {}' '#[rustfmt::skip]' 'pub struct Deep;' >"$nested/src/lib.rs"
expect_fail path "$nested" 'src/lib.rs:2:' 'rustfmt::skip'

multiple=$(case_dir multiple)
printf '%s\n' '#[rustfmt::skip]' 'pub struct One;' '' '#![rustfmt::skip]' >"$multiple/lib.rs"
expect_fail multiple "$multiple" 'rustfmt-skip: 2 处禁止的 rustfmt::skip 属性。'
