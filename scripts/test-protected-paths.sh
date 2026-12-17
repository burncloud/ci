#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
check=$root/scripts/check-protected-paths.sh
explain='protected: 这是预期行为：改了受保护路径，这项检查会一直失败；批准不会让它变绿；需要仓库管理员在 PR 里 bypass 合并。'
exempt_notice='protected: 当前仓库是 burncloud/ci。命中项已记录，不阻断。其他仓库会失败。'

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

case_dir() {
  local name=$1
  local dir="${tmp}/${name}"
  mkdir -p "$dir"
  printf '%s\n' "$dir"
}

run_case() {
  local dir=$1
  shift
  local args=(--changed "${dir}/changed")
  if [[ -f "${dir}/lints" ]]; then
    args+=(--lints "${dir}/lints")
  fi
  args+=("$@")
  bash "$check" "${args[@]}"
}

expect_ok() {
  local name=$1
  local dir=$2
  shift 2
  local status=0
  local out
  out=$(run_case "$dir" "$@" 2>&1) || status=$?
  if [[ "$status" -ne 0 ]]; then
    echo "FAIL ${name}: 应当通过，实际 exit ${status}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if grep -F -- "$explain" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 通过时不应输出失败说明" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  echo "PASS ${name}"
}

expect_exempt() {
  local name=$1
  local dir=$2
  local needle=$3
  shift 3
  local status=0
  local out
  out=$(run_case "$dir" --exempt "$@" 2>&1) || status=$?
  if [[ "$status" -ne 0 ]]; then
    echo "FAIL ${name}: 豁免模式应当退出 0，实际 exit ${status}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -e "$needle" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 输出缺少命中项 ${needle}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -x -e "$exempt_notice" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 输出缺少豁免提示" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if grep -F -- "$explain" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 豁免模式不应输出失败说明" >&2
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
  out=$(run_case "$dir" "$@" 2>&1) || status=$?
  if [[ "$status" -eq 0 ]]; then
    echo "FAIL ${name}: 应当失败" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -e "$needle" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 输出缺少 ${needle}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -x -e "$explain" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 输出缺少预期行为说明" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -x -e "::error::${explain}" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 输出缺少 GitHub Actions 错误注释" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  echo "PASS ${name}"
}

make_cargo_case() {
  local name=$1
  local changed_line=$2
  local cargo_path=$3
  local before_body=$4
  local after_body=$5
  local dir
  dir=$(case_dir "$name")
  printf '%s\n' "$changed_line" >"${dir}/changed"
  printf '%s' "$before_body" >"${dir}/before"
  printf '%s' "$after_body" >"${dir}/after"
  printf '%s|%s|%s\n' "$cargo_path" "${dir}/before" "${dir}/after" >"${dir}/lints"
  printf '%s\n' "$dir"
}

make_rename_case() {
  local name=$1
  local old_path=$2
  local new_path=$3
  local old_before=$4
  local new_after=$5
  local dir
  dir=$(case_dir "$name")
  printf 'removed\t%s\nrenamed\t%s\n' "$old_path" "$new_path" >"${dir}/changed"
  printf '%s' "$old_before" >"${dir}/before-old"
  : >"${dir}/after-old"
  : >"${dir}/before-new"
  printf '%s' "$new_after" >"${dir}/after-new"
  printf '%s|%s|%s\n%s|%s|%s\n' \
    "$old_path" "${dir}/before-old" "${dir}/after-old" \
    "$new_path" "${dir}/before-new" "${dir}/after-new" >"${dir}/lints"
  printf '%s\n' "$dir"
}

member_ws_true=$'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints]\nworkspace = true\n'
member_ws_true_v2=$'[package]\nname = "a"\nversion = "0.2.0"\n\n[lints]\nworkspace = true\n'
member_no_lints=$'[package]\nname = "a"\nversion = "0.1.0"\n'
member_no_lints_v2=$'[package]\nname = "a"\nversion = "0.2.0"\n'
member_custom_lints=$'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints.rust]\nunsafe_code = "forbid"\n'
member_custom_lints_v2=$'[package]\nname = "a"\nversion = "0.2.0"\n\n[lints.rust]\nunsafe_code = "forbid"\n'
standalone_ws_v1=$'[package]\nname = "harness"\nversion = "0.1.0"\n\n[workspace]\n\n[lints.rust]\nunsafe_code = "forbid"\n'
standalone_ws_v2=$'[package]\nname = "harness"\nversion = "9.9.9"\n\n[workspace]\n\n[lints.rust]\nunsafe_code = "forbid"\n'
standalone_ws_lints_changed=$'[package]\nname = "harness"\nversion = "0.1.0"\n\n[workspace]\n\n[lints.rust]\nunsafe_code = "warn"\n'
root_ws_v1=$'[workspace]\nmembers = ["crates/a"]\n\n[workspace.lints.rust]\nunsafe_code = "forbid"\n\n[workspace.lints.clippy]\npedantic = "warn"\n'
root_ws_v2=$'[workspace]\nmembers = ["crates/a", "crates/b"]\n\n[workspace.lints.rust]\nunsafe_code = "forbid"\n\n[workspace.lints.clippy]\npedantic = "warn"\n'

d=$(make_cargo_case member_added_ws_true $'added\tcrates/new/Cargo.toml' 'crates/new/Cargo.toml' '' "$member_ws_true")
expect_ok member-added-workspace-true "$d"

d=$(make_cargo_case member_added_dotted $'added\tcrates/dotted/Cargo.toml' 'crates/dotted/Cargo.toml' '' $'lints.workspace = true\n\n[package]\nname = "d"\nversion = "0.1.0"\n')
expect_ok member-added-dotted-workspace-true "$d"

d=$(make_cargo_case member_added_inline $'added\tcrates/inline/Cargo.toml' 'crates/inline/Cargo.toml' '' $'lints = { workspace = true }\n\n[package]\nname = "i"\nversion = "0.1.0"\n')
expect_ok member-added-inline-workspace-true "$d"

d=$(make_cargo_case member_added_under_package $'added\tcrates/bad/Cargo.toml' 'crates/bad/Cargo.toml' '' $'[package]\nname = "b"\nversion = "0.1.0"\nlints.workspace = true\n')
expect_fail member-added-lints-under-package "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_modified_unchanged $'modified\tcrates/a/Cargo.toml' 'crates/a/Cargo.toml' "$member_ws_true" "$member_ws_true_v2")
expect_ok member-modified-unchanged-workspace-true "$d"

d=$(make_cargo_case member_modified_adopt $'modified\tcrates/a/Cargo.toml' 'crates/a/Cargo.toml' "$member_no_lints" "$member_ws_true")
expect_ok member-modified-adopt-workspace-true "$d"

d=$(make_cargo_case member_added_missing $'added\tcrates/new/Cargo.toml' 'crates/new/Cargo.toml' '' "$member_no_lints")
expect_fail member-added-missing-lints "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_added_clippy $'added\tcrates/new/Cargo.toml' 'crates/new/Cargo.toml' '' $'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints.clippy]\npedantic = "allow"\n')
expect_fail member-added-clippy-allow "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_added_ws_and_clippy $'added\tcrates/new/Cargo.toml' 'crates/new/Cargo.toml' '' $'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints]\nworkspace = true\n\n[lints.clippy]\npedantic = "allow"\n')
expect_fail member-added-workspace-plus-clippy "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_added_ws_extra $'added\tcrates/new/Cargo.toml' 'crates/new/Cargo.toml' '' $'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints]\nworkspace = true\nextra = true\n')
expect_fail member-added-workspace-plus-extra-key "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_added_ws_false $'added\tcrates/new/Cargo.toml' 'crates/new/Cargo.toml' '' $'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints]\nworkspace = false\n')
expect_fail member-added-workspace-false "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_added_ws_int $'added\tcrates/new/Cargo.toml' 'crates/new/Cargo.toml' '' $'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints]\nworkspace = 1\n')
expect_fail member-added-workspace-int "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_added_ws_str $'added\tcrates/new/Cargo.toml' 'crates/new/Cargo.toml' '' $'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints]\nworkspace = "true"\n')
expect_fail member-added-workspace-string "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_added_ws_subtable $'added\tcrates/new/Cargo.toml' 'crates/new/Cargo.toml' '' $'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints.workspace]\nfoo = true\n')
expect_fail member-added-workspace-subtable "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_added_fake_ws $'added\tcrates/evil/Cargo.toml' 'crates/evil/Cargo.toml' '' $'[package]\nname = "evil"\nversion = "0.1.0"\n\n[workspace]\n')
expect_fail member-added-fake-workspace "$d" '新增或删除了 [workspace] 表'

d=$(make_cargo_case member_added_ws_with_lints_ws_true $'added\tcrates/evil/Cargo.toml' 'crates/evil/Cargo.toml' '' $'[package]\nname = "evil"\nversion = "0.1.0"\n\n[workspace]\n\n[lints]\nworkspace = true\n')
expect_fail member-added-workspace-with-lints-ws-true "$d" 'lints、workspace.lints、patch 或 replace 发生了变化'

d=$(make_cargo_case member_added_patch $'added\tcrates/evil/Cargo.toml' 'crates/evil/Cargo.toml' '' $'[package]\nname = "evil"\nversion = "0.1.0"\n\n[lints]\nworkspace = true\n\n[patch.crates-io]\nfoo = { path = "v" }\n')
expect_fail member-added-with-patch "$d" 'workspace.lints、patch 或 replace 发生了变化'

d=$(make_cargo_case member_modified_still_missing $'modified\tcrates/legacy/Cargo.toml' 'crates/legacy/Cargo.toml' "$member_no_lints" "$member_no_lints_v2")
expect_ok member-modified-missing-lints "$d"

d=$(make_cargo_case member_modified_custom_unchanged $'modified\tcrates/custom/Cargo.toml' 'crates/custom/Cargo.toml' "$member_custom_lints" "$member_custom_lints_v2")
expect_ok member-modified-custom-lints-unchanged "$d"

d=$(make_cargo_case member_modified_add_custom_lints $'modified\tcrates/legacy/Cargo.toml' 'crates/legacy/Cargo.toml' "$member_no_lints" $'[package]\nname = "a"\nversion = "0.2.0"\n\n[lints.clippy]\npedantic = "allow"\n')
expect_fail member-modified-add-custom-lints "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_modified_add_workspace $'modified\tcrates/legacy/Cargo.toml' 'crates/legacy/Cargo.toml' "$member_no_lints" $'[package]\nname = "a"\nversion = "0.2.0"\n\n[workspace]\n')
expect_fail member-modified-add-workspace "$d" '新增或删除了 [workspace] 表'

d=$(make_cargo_case standalone_ws_version_changed $'modified\tbaseline/harness/Cargo.toml' 'baseline/harness/Cargo.toml' "$standalone_ws_v1" "$standalone_ws_v2")
expect_ok standalone-workspace-version-changed "$d"

d=$(make_cargo_case standalone_ws_lints_changed $'modified\tbaseline/harness/Cargo.toml' 'baseline/harness/Cargo.toml' "$standalone_ws_v1" "$standalone_ws_lints_changed")
expect_fail standalone-workspace-lints-changed "$d" 'lints、workspace.lints、patch 或 replace 发生了变化'

d=$(make_cargo_case standalone_ws_patch_changed $'modified\tbaseline/harness/Cargo.toml' 'baseline/harness/Cargo.toml' "$standalone_ws_v1" "${standalone_ws_v1}"$'\n[patch.crates-io]\nserde = { path = "vendor/serde" }\n')
expect_fail standalone-workspace-patch-changed "$d" 'lints、workspace.lints、patch 或 replace 发生了变化'

d=$(make_cargo_case member_copied_ws_true $'copied\tcrates/copy/Cargo.toml' 'crates/copy/Cargo.toml' '' "$member_ws_true")
expect_ok member-copied-workspace-true "$d"

d=$(make_cargo_case member_copied_missing $'copied\tcrates/copy/Cargo.toml' 'crates/copy/Cargo.toml' '' "$member_no_lints")
expect_fail member-copied-missing-lints "$d" '必须恰好为 workspace = true'

d=$(make_rename_case member_renamed_pair_ok 'crates/old/Cargo.toml' 'crates/new/Cargo.toml' "$member_ws_true" "$member_ws_true")
expect_ok member-renamed-pair-workspace-true "$d"

d=$(make_rename_case member_renamed_pair_missing 'crates/old/Cargo.toml' 'crates/new/Cargo.toml' "$member_no_lints" "$member_no_lints")
expect_fail member-renamed-pair-missing-lints "$d" '必须恰好为 workspace = true'

d=$(make_rename_case member_renamed_pair_weakened 'crates/old/Cargo.toml' 'crates/new/Cargo.toml' "$member_ws_true" $'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints.clippy]\npedantic = "allow"\n')
expect_fail member-renamed-pair-weakened-lints "$d" '必须恰好为 workspace = true'

d=$(make_cargo_case member_modified_empty_before $'modified\tcrates/a/Cargo.toml' 'crates/a/Cargo.toml' '' "$member_ws_true")
expect_fail member-modified-empty-before "$d" '在修改状态下旧文本为空，拒绝放行'

d=$(make_cargo_case member_modified_empty_before_no_lints $'modified\tcrates/a/Cargo.toml' 'crates/a/Cargo.toml' '' "$member_no_lints")
expect_fail member-modified-empty-before-missing-lints "$d" '在修改状态下旧文本为空，拒绝放行'

d=$(make_cargo_case root_modified_empty_before $'modified\tCargo.toml' 'Cargo.toml' '' "$member_no_lints")
expect_fail root-modified-empty-before "$d" '在修改状态下旧文本为空，拒绝放行'

d=$(make_cargo_case root_ws_members $'modified\tCargo.toml' 'Cargo.toml' "$root_ws_v1" "$root_ws_v2")
expect_ok root-workspace-members-changed "$d"

d=$(make_cargo_case root_ws_lints_changed $'modified\tCargo.toml' 'Cargo.toml' "$root_ws_v1" $'[workspace]\nmembers = ["crates/a"]\n\n[workspace.lints.rust]\nunsafe_code = "forbid"\n\n[workspace.lints.clippy]\npedantic = "allow"\n')
expect_fail root-workspace-lints-changed "$d" 'lints、workspace.lints、patch 或 replace 发生了变化'

d=$(make_cargo_case root_ws_lints_removed $'modified\tCargo.toml' 'Cargo.toml' "$root_ws_v1" $'[workspace]\nmembers = ["crates/a"]\n')
expect_fail root-workspace-lints-removed "$d" 'lints、workspace.lints、patch 或 replace 发生了变化'

d=$(make_cargo_case root_patch_changed $'modified\tCargo.toml' 'Cargo.toml' "$root_ws_v1" "${root_ws_v1}"$'\n[patch.crates-io]\nserde = { path = "vendor/serde" }\n')
expect_fail root-patch-changed "$d" 'lints、workspace.lints、patch 或 replace 发生了变化'

d=$(make_cargo_case root_replace_changed $'modified\tCargo.toml' 'Cargo.toml' "$root_ws_v1" "${root_ws_v1}"$'\n[replace]\n"serde:1.0.0" = { path = "vendor/serde" }\n')
expect_fail root-replace-changed "$d" 'lints、workspace.lints、patch 或 replace 发生了变化'

d=$(make_cargo_case member_existing_deleted $'modified\tcrates/a/Cargo.toml' 'crates/a/Cargo.toml' "$member_ws_true" "$member_no_lints")
expect_fail member-existing-lints-deleted "$d" '已有的 [lints] 段被删除或修改'

d=$(make_cargo_case member_existing_altered $'modified\tcrates/a/Cargo.toml' 'crates/a/Cargo.toml' "$member_ws_true" $'[package]\nname = "a"\nversion = "0.1.0"\n\n[lints.clippy]\npedantic = "allow"\n')
expect_fail member-existing-lints-altered "$d" '已有的 [lints] 段被删除或修改'

d=$(make_cargo_case member_custom_to_ws $'modified\tcrates/custom/Cargo.toml' 'crates/custom/Cargo.toml' "$member_custom_lints" "$member_ws_true")
expect_fail member-existing-custom-lints-to-workspace "$d" '已有的 [lints] 段被删除或修改'

d=$(make_cargo_case root_existing_deleted $'modified\tCargo.toml' 'Cargo.toml' "$member_custom_lints" "$member_no_lints")
expect_fail root-existing-lints-deleted "$d" 'lints、workspace.lints、patch 或 replace 发生了变化'

d=$(make_cargo_case root_existing_unchanged $'modified\tCargo.toml' 'Cargo.toml' "$member_custom_lints" "$member_custom_lints_v2")
expect_ok root-existing-lints-unchanged "$d"

d=$(make_cargo_case root_removed $'removed\tCargo.toml' 'Cargo.toml' "$root_ws_v1" '')
expect_fail root-removed "$d" 'protected: Cargo.toml 匹配 Cargo.toml@removed'

d=$(make_cargo_case member_removed $'removed\tcrates/old/Cargo.toml' 'crates/old/Cargo.toml' "$member_ws_true" '')
expect_ok member-removed "$d"

d=$(make_cargo_case member_emptied $'modified\tcrates/old/Cargo.toml' 'crates/old/Cargo.toml' "$member_ws_true" '')
expect_fail member-emptied-modified "$d" '已有的 [lints] 段被删除或修改'

d=$(make_cargo_case member_emptied_no_lints $'modified\tcrates/old/Cargo.toml' 'crates/old/Cargo.toml' "$member_no_lints" '')
expect_fail member-emptied-modified-no-lints "$d" '新文本为空，拒绝放行'

d=$(make_cargo_case invalid_before $'modified\tcrates/a/Cargo.toml' 'crates/a/Cargo.toml' $'[package\nname = "broken"\n' "$member_ws_true")
expect_fail invalid-toml-before "$d" '旧文本无法解析'

d=$(make_cargo_case invalid_after $'added\tcrates/a/Cargo.toml' 'crates/a/Cargo.toml' '' $'[lints\nworkspace = true\n')
expect_fail invalid-toml-after "$d" '新文本无法解析'

d=$(case_dir missing_lints_flag)
printf 'added\tcrates/new/Cargo.toml\n' >"${d}/changed"
expect_fail missing-lints-flag "$d" '没有提供内容来判断受保护的表，拒绝放行。'

d=$(case_dir missing_lints_entry)
printf 'added\tcrates/new/Cargo.toml\n' >"${d}/changed"
: >"${d}/lints"
expect_fail missing-lints-entry "$d" '没有提供内容来判断受保护的表，拒绝放行。'

d=$(case_dir missing_after_file)
printf 'added\tcrates/new/Cargo.toml\n' >"${d}/changed"
: >"${d}/before"
printf 'crates/new/Cargo.toml|%s|%s\n' "${d}/before" "${d}/does-not-exist" >"${d}/lints"
expect_fail missing-after-file "$d" '缺少用于比较 [lints] 的文件内容，拒绝放行。'

d=$(case_dir other_github)
printf 'modified\t.github/workflows/ci.yml\n' >"${d}/changed"
expect_fail other-protected-github "$d" 'protected: .github/workflows/ci.yml 匹配 .github/'
expect_exempt other-protected-exempt "$d" 'protected: .github/workflows/ci.yml 匹配 .github/'

d=$(make_cargo_case lints_fail_exempt $'added\tcrates/new/Cargo.toml' 'crates/new/Cargo.toml' '' "$member_no_lints")
expect_exempt lints-fail-exempt "$d" '必须恰好为 workspace = true'

d=$(case_dir unprotected_rs)
printf 'modified\tsrc/lib.rs\n' >"${d}/changed"
expect_ok unprotected-rs "$d"

(
  export GITHUB_REPOSITORY=burncloud/console GITHUB_REF=refs/pull/39/merge
  export HEAD_SHA=04315d6548012e6eb85b80db1237e41084abf13f
  path=web/dioxus/Cargo.toml
  manifest=$'[package]\nname="burncloud-console-web"\n[lints.rust]\nunsafe_code="forbid"\n'
  d=$(make_cargo_case console-standalone $'added\t'"$path" "$path" '' "$manifest")
  expect_ok console-standalone "$d"
  GITHUB_REPOSITORY=burncloud/next expect_fail console-other-repo "$d" '必须恰好为 workspace = true'
  GITHUB_REF=refs/pull/40/merge expect_fail console-other-pr "$d" '必须恰好为 workspace = true'
  HEAD_SHA=other expect_fail console-other-head "$d" '必须恰好为 workspace = true'
  d=$(make_cargo_case console-weaker $'added\t'"$path" "$path" '' "${manifest/forbid/allow}")
  expect_fail console-weaker "$d" '必须恰好为 workspace = true'
  d=$(make_cargo_case console-edit $'modified\t'"$path" "$path" "$manifest" "${manifest/forbid/allow}")
  expect_fail console-edit "$d" '已有的 [lints]'
  d=$(make_cargo_case console-patch $'added\t'"$path" "$path" '' "$manifest"$'\n[patch.crates-io]\n')
  expect_fail console-patch "$d" 'patch 或 replace'
)
