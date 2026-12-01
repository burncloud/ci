#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
script=${root}/scripts/run-exhaustive-lints.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

real_cargo=$(command -v cargo || true)
bin=${tmp}/bin
mkdir -p "$bin"
log=${tmp}/shim.log
out=${tmp}/out.txt
cat >"${bin}/cargo" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${EXHAUSTIVE_SHIM_LOG:-}" ]]; then
  printf 'cwd %s\n' "$PWD" >>"${EXHAUSTIVE_SHIM_LOG}"
fi
if [[ "${1:-}" == "clippy" ]]; then
  printf 'clippy-cwd %s\n%s\n' "$PWD" "$*" >>"${EXHAUSTIVE_SHIM_LOG:?}"
  prev=""
  pkg=""
  for arg in "$@"; do
    if [[ "$prev" == "--package" ]]; then
      pkg=$arg
    fi
    prev=$arg
  done
  if [[ -n "${EXHAUSTIVE_SHIM_FAIL:-}" && "$pkg" == "$EXHAUSTIVE_SHIM_FAIL" ]]; then
    printf '%s\n' "error: #[non_exhaustive] is required (clippy::exhaustive_enums)" >&2
    printf '%s\n' "error: #[non_exhaustive] is required (clippy::exhaustive_structs)" >&2
    exit 101
  fi
  case " $* " in
    *" -F clippy::exhaustive_enums "*) ;;
    *)
      printf '%s\n' "shim: 缺少 clippy::exhaustive_enums" >&2
      exit 102
      ;;
  esac
  case " $* " in
    *" -F clippy::exhaustive_structs "*) ;;
    *)
      printf '%s\n' "shim: 缺少 clippy::exhaustive_structs" >&2
      exit 102
      ;;
  esac
  exit 0
fi
exec "${REAL_CARGO:?}" "$@"
EOF
chmod 755 "${bin}/cargo"

write_lib() {
  local dir=$1
  local name=$2
  local body=$3
  mkdir -p "${dir}/src"
  printf '%s\n' "[package]" "name = \"${name}\"" 'version = "0.1.0"' 'edition = "2021"' 'publish = false' >"${dir}/Cargo.toml"
  printf '%s\n' "$body" >"${dir}/src/lib.rs"
}

write_bin() {
  local dir=$1
  local name=$2
  mkdir -p "${dir}/src"
  printf '%s\n' "[package]" "name = \"${name}\"" 'version = "0.1.0"' 'edition = "2021"' 'publish = false' >"${dir}/Cargo.toml"
  printf '%s\n' 'pub enum Kind {' '    A,' '}' '' 'pub struct State {' '    pub value: i32,' '}' '' 'fn main() {}' >"${dir}/src/main.rs"
}

write_workspace() {
  local dest=$1
  shift
  {
    printf '%s\n' '[workspace]' 'resolver = "2"' 'members = ['
    local member
    for member in "$@"; do
      printf '  "%s",\n' "$member"
    done
    printf '%s\n' ']'
  } >"$dest"
}

init_repo() {
  local dir=$1
  git init -q -b main "$dir"
  git -C "$dir" config user.email exhaustive-test@example.com
  git -C "$dir" config user.name exhaustive-test
}

snap() {
  local dir=$1
  local message=$2
  git -C "$dir" add -A
  git -C "$dir" -c commit.gpgsign=false commit -q -m "$message"
  git -C "$dir" rev-parse HEAD
}

run_at() {
  local dir=$1
  local mode=$2
  local base=$3
  local fail_pkg=$4
  local wd=${5:-.}
  : >"$log"
  status=0
  (
    cd "$dir"
    PATH="${bin}:${PATH}" \
      EXHAUSTIVE_SHIM_LOG="$log" \
      EXHAUSTIVE_SHIM_FAIL="$fail_pkg" \
      REAL_CARGO="$real_cargo" \
      WORKING_DIRECTORY="$wd" \
      SEMVER_BASELINE="$mode" \
      BASE_SHA="$base" \
      bash "$script"
  ) >"$out" 2>&1 || status=$?
}

fail() {
  printf '%s\n' "$*" >&2
  printf '%s\n' "--- output ---" >&2
  cat "$out" >&2
  printf '%s\n' "--- shim ---" >&2
  cat "$log" >&2
  exit 1
}

expect_status() {
  local name=$1
  local want=$2
  if [[ "$status" -ne "$want" ]]; then
    fail "FAIL ${name}: 预期 exit ${want}，实际 exit ${status}"
  fi
}

expect_line() {
  local name=$1
  local text=$2
  if ! grep -F -e "$text" "$out" >/dev/null; then
    fail "FAIL ${name}: 输出没有 ${text}"
  fi
}

expect_absent() {
  local name=$1
  local text=$2
  if grep -F -e "$text" "$out" >/dev/null; then
    fail "FAIL ${name}: 输出不应包含 ${text}"
  fi
}

expect_clippy() {
  local name=$1
  local pkg=$2
  if ! grep -F -e "--package ${pkg}" "$log" >/dev/null; then
    fail "FAIL ${name}: 没有对 ${pkg} 跑 clippy"
  fi
  if ! grep -F -e 'clippy::exhaustive_enums' "$log" >/dev/null; then
    fail "FAIL ${name}: clippy 参数缺少 clippy::exhaustive_enums"
  fi
  if ! grep -F -e 'clippy::exhaustive_structs' "$log" >/dev/null; then
    fail "FAIL ${name}: clippy 参数缺少 clippy::exhaustive_structs"
  fi
}

expect_not_clippy() {
  local name=$1
  local pkg=$2
  if grep -F -e "--package ${pkg}" "$log" >/dev/null; then
    fail "FAIL ${name}: 不应调用 --package ${pkg}"
  fi
}

expect_lint() {
  local name=$1
  local lint=$2
  if ! grep -F -e "clippy::${lint}" -e "clippy::${lint//_/-}" "$out" >/dev/null; then
    fail "FAIL ${name}: 输出没有 ${lint} 诊断"
  fi
}

unmarked=$'pub enum Kind {\n    A,\n}\n\npub struct State {\n    pub value: i32,\n}\n'
marked=$'#[non_exhaustive]\npub enum Kind {\n    A,\n}\n\n#[non_exhaustive]\npub struct State {\n    pub value: i32,\n}\n'

existing=${tmp}/existing
init_repo "$existing"
write_workspace "$existing/Cargo.toml" crates/oldlib
write_lib "$existing/crates/oldlib" oldlib "$unmarked"
existing_base=$(snap "$existing" baseline)
run_at "$existing" "$existing_base" "" ""
expect_status existing 0
expect_line existing "exhaustive: 基线库包: oldlib"
expect_line existing "exhaustive: 当前库包: oldlib"
expect_line existing "exhaustive: 没有新增库包，跳过。"
expect_absent existing "--package oldlib"
expect_not_clippy existing oldlib
printf '%s\n' "PASS existing exit ${status}"

added=${tmp}/added
init_repo "$added"
write_workspace "$added/Cargo.toml" crates/oldlib
write_lib "$added/crates/oldlib" oldlib 'pub fn value() -> i32 { 1 }'
added_base=$(snap "$added" baseline)
write_workspace "$added/Cargo.toml" crates/oldlib crates/fresh
write_lib "$added/crates/fresh" fresh "$unmarked"
snap "$added" current >/dev/null
run_at "$added" "$added_base" "" fresh
expect_status added 101
expect_line added "exhaustive: 新增库包: fresh"
expect_line added "exhaustive: --package fresh"
expect_clippy added fresh
expect_not_clippy added oldlib
if ! grep -F -e 'clippy::exhaustive_enums' "$out" >/dev/null; then
  fail "FAIL added: 输出没有 clippy::exhaustive_enums"
fi
if ! grep -F -e 'clippy::exhaustive_structs' "$out" >/dev/null; then
  fail "FAIL added: 输出没有 clippy::exhaustive_structs"
fi
printf '%s\n' "PASS added exit ${status}"

marked_case=${tmp}/marked
init_repo "$marked_case"
write_workspace "$marked_case/Cargo.toml" crates/oldlib
write_lib "$marked_case/crates/oldlib" oldlib 'pub fn value() -> i32 { 1 }'
marked_base=$(snap "$marked_case" baseline)
write_workspace "$marked_case/Cargo.toml" crates/oldlib crates/fresh
write_lib "$marked_case/crates/fresh" fresh "$marked"
snap "$marked_case" current >/dev/null
run_at "$marked_case" "$marked_base" "" ""
expect_status marked 0
expect_line marked "exhaustive: --package fresh"
expect_line marked "exhaustive: fresh 通过。"
expect_clippy marked fresh
expect_not_clippy marked oldlib
printf '%s\n' "PASS marked exit ${status}"

binary=${tmp}/binary
init_repo "$binary"
write_workspace "$binary/Cargo.toml" crates/oldlib
write_lib "$binary/crates/oldlib" oldlib 'pub fn value() -> i32 { 1 }'
binary_base=$(snap "$binary" baseline)
write_workspace "$binary/Cargo.toml" crates/oldlib crates/tool
write_bin "$binary/crates/tool" tool
snap "$binary" current >/dev/null
run_at "$binary" "$binary_base" "" tool
expect_status binary 0
expect_line binary "exhaustive: 没有新增库包，跳过。"
expect_absent binary "--package tool"
expect_not_clippy binary tool
printf '%s\n' "PASS binary exit ${status}"

subdir=${tmp}/subdir
init_repo "$subdir"
mkdir -p "$subdir/app"
write_workspace "$subdir/app/Cargo.toml" crates/oldlib
write_lib "$subdir/app/crates/oldlib" oldlib "$unmarked"
subdir_base=$(snap "$subdir" baseline)
for wd in app/ app/. app/./ app//. app/foo/..; do
  run_at "$subdir" "$subdir_base" "" "" "$wd"
  expect_status "subdir ${wd}" 0
  expect_line "subdir ${wd}" "exhaustive: 没有新增库包，跳过。"
  expect_absent "subdir ${wd}" "--package oldlib"
  expect_not_clippy "subdir ${wd}" oldlib
  printf '%s\n' "PASS subdir-wd ${wd} exit ${status}"
done
for wd in "$subdir/app" .. ../subdir/app app/../../subdir/app; do
  run_at "$subdir" "$subdir_base" "" "" "$wd"; expect_status "bad-wd ${wd}" 1; expect_line "bad-wd ${wd}" "exhaustive: 工作区路径非法（绝对路径或越出仓库根）: ${wd}"
done

nested_workspace=${tmp}/nested-workspace
init_repo "$nested_workspace"
mkdir -p "$nested_workspace/app/.cargo"
printf '%s\n' '[build]' 'rustflags = ["--cfg", "exhaustive_probe"]' >"$nested_workspace/app/.cargo/config.toml"
write_workspace "$nested_workspace/app/Cargo.toml" crates/oldlib
write_lib "$nested_workspace/app/crates/oldlib" oldlib 'pub fn value() -> i32 { 1 }'
nested_workspace_base=$(snap "$nested_workspace" baseline)
write_workspace "$nested_workspace/app/Cargo.toml" crates/oldlib crates/fresh
write_lib "$nested_workspace/app/crates/fresh" fresh "$unmarked"
snap "$nested_workspace" current >/dev/null
run_at "$nested_workspace" "$nested_workspace_base" "" fresh "app/"
expect_status nested-workspace 101
if ! grep -F -x -e "clippy-cwd ${nested_workspace}/app" "$log" >/dev/null; then
  fail "FAIL nested-workspace: 没有在 app 目录内调用 cargo clippy"
fi
printf '%s\n' "PASS nested-workspace exit ${status}"

base_mode=${tmp}/base-mode
init_repo "$base_mode"
write_workspace "$base_mode/Cargo.toml" crates/oldlib
write_lib "$base_mode/crates/oldlib" oldlib 'pub fn value() -> i32 { 1 }'
base_mode_base=$(snap "$base_mode" baseline)
write_workspace "$base_mode/Cargo.toml" crates/oldlib crates/fresh
write_lib "$base_mode/crates/fresh" fresh "$unmarked"
snap "$base_mode" current >/dev/null
run_at "$base_mode" base "$base_mode_base" fresh
expect_status base_mode 101
expect_clippy base_mode fresh
expect_not_clippy base_mode oldlib
printf '%s\n' "PASS base exit ${status}"

without_base=${tmp}/without-base
init_repo "$without_base"
write_workspace "$without_base/Cargo.toml" crates/oldlib
write_lib "$without_base/crates/oldlib" oldlib 'pub fn value() -> i32 { 1 }'
snap "$without_base" baseline >/dev/null
run_at "$without_base" base "" ""
expect_status without_base 1
expect_line without_base "exhaustive: baseline=base，但当前事件没有 pull request 的 base sha。"
printf '%s\n' "PASS without-base exit ${status}"

auto=${tmp}/auto
init_repo "$auto"
write_workspace "$auto/Cargo.toml" crates/oldlib
write_lib "$auto/crates/oldlib" oldlib 'pub fn value() -> i32 { 1 }'
snap "$auto" baseline >/dev/null
run_at "$auto" auto "" ""
expect_status auto 0
expect_line auto "exhaustive: 没有 pull request base，也没有 tag，跳过。"
printf '%s\n' "PASS auto exit ${status}"

tagged=${tmp}/tagged
init_repo "$tagged"
write_workspace "$tagged/Cargo.toml" crates/oldlib
write_lib "$tagged/crates/oldlib" oldlib "$unmarked"
tagged_base=$(snap "$tagged" baseline)
git -C "$tagged" tag v0.1.0 "$tagged_base"
write_workspace "$tagged/Cargo.toml" crates/oldlib crates/fresh
write_lib "$tagged/crates/fresh" fresh "$unmarked"
snap "$tagged" current >/dev/null
run_at "$tagged" auto "" fresh
expect_status tagged 101
expect_line tagged "exhaustive: 基线库包: oldlib"
expect_line tagged "exhaustive: 当前库包: fresh oldlib"
expect_clippy tagged fresh
expect_not_clippy tagged oldlib
printf '%s\n' "PASS tagged exit ${status}"

new_manifest=${tmp}/new-manifest
init_repo "$new_manifest"
printf '%s\n' 'placeholder' >"$new_manifest/README.md"
new_manifest_base=$(snap "$new_manifest" baseline)
write_workspace "$new_manifest/Cargo.toml" crates/oldlib
write_lib "$new_manifest/crates/oldlib" oldlib "$unmarked"
snap "$new_manifest" current >/dev/null
run_at "$new_manifest" "$new_manifest_base" "" oldlib
expect_status new-manifest 101
expect_line new-manifest "exhaustive: 基线 ${new_manifest_base} 上不存在 Cargo.toml，视为新 crate。"
expect_line new-manifest "exhaustive: --package oldlib"
expect_clippy new-manifest oldlib
printf '%s\n' "PASS new-manifest exit ${status}"

new_manifest_ok=${tmp}/new-manifest-ok
init_repo "$new_manifest_ok"
printf '%s\n' 'placeholder' >"$new_manifest_ok/README.md"
new_manifest_ok_base=$(snap "$new_manifest_ok" baseline)
write_workspace "$new_manifest_ok/Cargo.toml" crates/oldlib
write_lib "$new_manifest_ok/crates/oldlib" oldlib "$marked"
snap "$new_manifest_ok" current >/dev/null
run_at "$new_manifest_ok" "$new_manifest_ok_base" "" ""
expect_status new-manifest-ok 0
expect_line new-manifest-ok "exhaustive: 基线 ${new_manifest_ok_base} 上不存在 Cargo.toml，视为新 crate。"
expect_line new-manifest-ok "exhaustive: --package oldlib"
expect_line new-manifest-ok "exhaustive: oldlib 通过。"
expect_clippy new-manifest-ok oldlib
printf '%s\n' "PASS new-manifest-ok exit ${status}"

if command -v cargo >/dev/null && cargo clippy --version >/dev/null 2>&1; then
  write_unmarked() {
    local dir=$1
    local name=$2
    mkdir -p "${dir}/src"
    printf '%s\n' "[package]" "name = \"${name}\"" 'version = "0.1.0"' 'edition = "2021"' 'publish = false' >"${dir}/Cargo.toml"
    printf '%s\n' 'pub enum Kind {' '    A,' '}' '' 'pub struct State {' '    pub value: i32,' '}' >"${dir}/src/lib.rs"
  }

  write_marked() {
    local dir=$1
    local name=$2
    mkdir -p "${dir}/src"
    printf '%s\n' "[package]" "name = \"${name}\"" 'version = "0.1.0"' 'edition = "2021"' 'publish = false' >"${dir}/Cargo.toml"
    printf '%s\n' '#[non_exhaustive]' 'pub enum Kind {' '    A,' '}' '' '#[non_exhaustive]' 'pub struct State {' '    pub value: i32,' '}' >"${dir}/src/lib.rs"
  }

  run_real() {
    local dir=$1
    local base=$2
    local wd=${3:-.}
    status=0
    (
      cd "$dir"
      WORKING_DIRECTORY="$wd" \
        SEMVER_BASELINE="$base" \
        BASE_SHA="" \
        bash "$script"
    ) >"$out" 2>&1 || status=$?
  }

  lock() { ( cd "$1" && cargo generate-lockfile --offline ) || { printf '%s\n' "FAIL lock: 离线生成 $1/Cargo.lock 失败" >&2; exit 1; }; }

  real_fail=${tmp}/real-fail
  init_repo "$real_fail"
  write_workspace "$real_fail/Cargo.toml" crates/oldlib
  write_unmarked "$real_fail/crates/oldlib" oldlib
  lock "$real_fail"
  real_fail_base=$(snap "$real_fail" baseline)
  write_workspace "$real_fail/Cargo.toml" crates/oldlib crates/fresh
  write_unmarked "$real_fail/crates/fresh" fresh
  lock "$real_fail"
  snap "$real_fail" current >/dev/null
  run_real "$real_fail" "$real_fail_base"
  expect_status real-clippy-fail 101
  expect_lint real-clippy-fail exhaustive_enums
  expect_lint real-clippy-fail exhaustive_structs
  printf '%s\n' "PASS real-clippy-fail exit ${status}"

  real_ok=${tmp}/real-ok
  init_repo "$real_ok"
  write_workspace "$real_ok/Cargo.toml" crates/oldlib
  write_unmarked "$real_ok/crates/oldlib" oldlib
  lock "$real_ok"
  real_ok_base=$(snap "$real_ok" baseline)
  write_workspace "$real_ok/Cargo.toml" crates/oldlib crates/fresh
  write_marked "$real_ok/crates/fresh" fresh
  lock "$real_ok"
  snap "$real_ok" current >/dev/null
  run_real "$real_ok" "$real_ok_base"
  expect_status real-clippy-ok 0
  expect_line real-clippy-ok "exhaustive: fresh 通过。"
  printf '%s\n' "PASS real-clippy-ok exit ${status}"

  real_cfg=${tmp}/real-cfg
  init_repo "$real_cfg"
  mkdir -p "$real_cfg/app/.cargo"
  printf '%s\n' '[build]' 'rustflags = ["--cfg", "exhaustive_probe"]' >"$real_cfg/app/.cargo/config.toml"
  write_workspace "$real_cfg/app/Cargo.toml" crates/oldlib
  write_unmarked "$real_cfg/app/crates/oldlib" oldlib
  lock "$real_cfg/app"
  real_cfg_base=$(snap "$real_cfg" baseline)
  write_workspace "$real_cfg/app/Cargo.toml" crates/oldlib crates/fresh
  write_lib "$real_cfg/app/crates/fresh" fresh $'#[cfg(not(exhaustive_probe))]\ncompile_error!("workspace config not applied");\n'
  lock "$real_cfg/app"
  snap "$real_cfg" current >/dev/null
  run_real "$real_cfg" "$real_cfg_base" "app/"
  expect_status real-config 0
  expect_line real-config "exhaustive: fresh 通过。"
  printf '%s\n' "PASS real-config exit ${status}"

  real_allow=${tmp}/real-allow
  init_repo "$real_allow"
  write_workspace "$real_allow/Cargo.toml" crates/oldlib
  write_unmarked "$real_allow/crates/oldlib" oldlib
  lock "$real_allow"
  real_allow_base=$(snap "$real_allow" baseline)
  write_workspace "$real_allow/Cargo.toml" crates/oldlib crates/fresh
  write_lib "$real_allow/crates/fresh" fresh $'#[allow(clippy::exhaustive_enums, reason = "keep")]\npub enum Kind {\n    A,\n}\n\n#[allow(clippy::exhaustive_structs, reason = "keep")]\npub struct State {\n    pub value: i32,\n}\n'
  lock "$real_allow"
  snap "$real_allow" current >/dev/null
  run_real "$real_allow" "$real_allow_base"
  expect_status real-clippy-allow 101
  expect_lint real-clippy-allow exhaustive_enums
  expect_lint real-clippy-allow exhaustive_structs
  printf '%s\n' "PASS real-clippy-allow exit ${status}"
fi
