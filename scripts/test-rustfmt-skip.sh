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

not_skip=$(case_dir not_skip)
cat >"$not_skip/lib.rs" <<'EOF'
#[doc = stringify!(rustfmt::skip)]
pub struct Documented;

#[cfg_attr(unix, doc = stringify!(rustfmt::skip))]
pub struct Conditional;

#[rustfmt skip]
pub struct Spaced;
EOF
expect_ok not-skip "$not_skip"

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

raw_outer=$(case_dir raw_outer)
printf '%s\n' '#[r#rustfmt::skip]' 'pub struct RawOuter;' >"$raw_outer/lib.rs"
expect_fail raw-outer "$raw_outer" 'lib.rs:1:' 'rustfmt::skip'

raw_skip=$(case_dir raw_skip)
printf '%s\n' '#[rustfmt::r#skip]' 'pub struct RawSkip;' >"$raw_skip/lib.rs"
expect_fail raw-skip "$raw_skip" 'lib.rs:1:' 'rustfmt::skip'

raw_both=$(case_dir raw_both)
printf '%s\n' '#[r#rustfmt::r#skip]' 'pub struct RawBoth;' >"$raw_both/lib.rs"
expect_fail raw-both "$raw_both" 'lib.rs:1:' 'rustfmt::skip'

raw_inner=$(case_dir raw_inner)
printf '%s\n' '#![r#rustfmt::skip]' '' 'pub fn value() {}' >"$raw_inner/lib.rs"
expect_fail raw-inner "$raw_inner" 'lib.rs:1:' 'rustfmt::skip'

raw_cfg=$(case_dir raw_cfg)
printf '%s\n' '#[cfg_attr(unix, r#rustfmt::skip)]' 'pub struct RawCfg;' >"$raw_cfg/lib.rs"
expect_fail raw-cfg "$raw_cfg" 'lib.rs:1:' 'rustfmt::skip'

raw_cfg_skip=$(case_dir raw_cfg_skip)
printf '%s\n' '#[cfg_attr(unix, rustfmt::r#skip)]' 'pub struct RawCfgSkip;' >"$raw_cfg_skip/lib.rs"
expect_fail raw-cfg-skip "$raw_cfg_skip" 'lib.rs:1:' 'rustfmt::skip'

raw_inner_cfg=$(case_dir raw_inner_cfg)
printf '%s\n' '#![cfg_attr(unix, r#rustfmt::r#skip)]' '' 'pub fn value() {}' >"$raw_inner_cfg/lib.rs"
expect_fail raw-inner-cfg "$raw_inner_cfg" 'lib.rs:1:' 'rustfmt::skip'

raw_cfg_outer=$(case_dir raw_cfg_outer)
printf '%s\n' '#[r#cfg_attr(unix, rustfmt::skip)]' 'pub struct RawCfgOuter;' >"$raw_cfg_outer/lib.rs"
expect_fail raw-cfg-outer "$raw_cfg_outer" 'lib.rs:1:' 'rustfmt::skip'

nested_cfg=$(case_dir nested_cfg)
printf '%s\n' '#[cfg_attr(unix, cfg_attr(target_os = "linux", rustfmt::skip))]' 'pub struct NestedCfg;' >"$nested_cfg/lib.rs"
expect_fail nested-cfg "$nested_cfg" 'lib.rs:1:' 'rustfmt::skip'

nested=$(case_dir nested)
mkdir -p "$nested/src"
printf '%s\n' 'pub fn value() {}' '#[rustfmt::skip]' 'pub struct Deep;' >"$nested/src/lib.rs"
expect_fail path "$nested" 'src/lib.rs:2:' 'rustfmt::skip'

multiple=$(case_dir multiple)
printf '%s\n' '#[rustfmt::skip]' 'pub struct One;' '' '#![rustfmt::skip]' >"$multiple/lib.rs"
expect_fail multiple "$multiple" 'rustfmt-skip: 2 处禁止的 rustfmt::skip 属性。'

between=$(case_dir between)
printf '%s\n' '#!' '// EXTERNAL: https://example.com' '[rustfmt::skip]' '#' '// EXTERNAL: https://example.com' '[rustfmt::skip]' 'pub struct A;' '# // EXTERNAL: https://example.com' '[rustfmt::skip]' 'pub struct B;' '#' '' '[rustfmt::skip]' 'pub struct C;' >"$between/lib.rs"
expect_fail comment-between "$between" 'rustfmt-skip: 4 处禁止的 rustfmt::skip 属性。'

bare=$(case_dir bare)
printf '%s\n' '#![rustfmt_skip]' '#[rustfmt_skip]' '#[r#rustfmt_skip]' 'pub struct Bare;' >"$bare/lib.rs"
expect_ok bare "$bare"

cfg_legacy=$(case_dir cfg_legacy)
cat >"$cfg_legacy/lib.rs" <<'EOF'
#![cfg_attr(rustfmt, rustfmt_skip)]
#[cfg_attr(rustfmt, rustfmt_skip)]
#[cfg_attr(all(rustfmt), rustfmt_skip)]
#[cfg_attr(any(rustfmt), rustfmt_skip)]
#[cfg_attr(unix, cfg_attr(rustfmt, rustfmt_skip))]
#[cfg_attr(rustfmt, r#rustfmt_skip)]
#[ cfg_attr( rustfmt , /* x */ rustfmt_skip ) ]
EOF
expect_fail cfg-attr-legacy "$cfg_legacy" 'rustfmt-skip: 7 处禁止的 rustfmt::skip 属性。' 'lib.rs:1:' 'lib.rs:2:' 'lib.rs:3:' 'lib.rs:4:' 'lib.rs:5:' 'lib.rs:6:' 'lib.rs:7:'
