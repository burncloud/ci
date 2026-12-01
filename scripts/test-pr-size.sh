#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
check=$root/scripts/check-pr-size.sh

cfg=$(mktemp)
trap 'rm -f "$cfg"' EXIT
export GIT_CONFIG_GLOBAL=$cfg
export GIT_CONFIG_NOSYSTEM=1
git config --global diff.renames false

new_repo() {
  local dir
  dir=$(mktemp -d)
  git -C "$dir" init -q -b main
  git -C "$dir" config user.name test
  git -C "$dir" config user.email test@example.com
  printf '%s\n' "$dir"
}

commit() {
  local dir=$1
  local msg=$2
  git -C "$dir" add -A
  GIT_AUTHOR_DATE='2026-01-01T00:00:00' GIT_COMMITTER_DATE='2026-01-01T00:00:00' git -C "$dir" commit -q --allow-empty -m "$msg"
}

write_lines() {
  local file=$1
  local n=$2
  local i
  mkdir -p -- "$(dirname -- "$file")"
  : >"$file"
  for ((i = 1; i <= n; i++)); do
    printf 'line-%s\n' "$i" >>"$file"
  done
}

run_check() {
  local dir=$1
  local base=$2
  local head=$3
  bash "$check" "$base" "$head" "$dir"
}

count_marker() {
  local text=$1
  local needle=$2
  local n=0
  local rest=$text
  while [[ "$rest" == *"$needle"* ]]; do
    rest=${rest#*"$needle"}
    n=$((n + 1))
  done
  printf '%s\n' "$n"
}

capture_check() {
  local dir=$1
  local base=$2
  local head=$3
  local err_file
  err_file=$(mktemp)
  check_status=0
  check_out=$(run_check "$dir" "$base" "$head" 2>"$err_file") || check_status=$?
  check_err=$(cat -- "$err_file")
  rm -f -- "$err_file"
}

show_streams() {
  printf '%s\n' "$check_out" >&2
  printf '%s\n' "$check_err" >&2
}

expect_ok() {
  local name=$1
  local dir=$2
  local base=$3
  local head=$4
  local total=$5
  shift 5
  capture_check "$dir" "$base" "$head"
  if [[ "$check_status" -ne 0 ]]; then
    echo "FAIL ${name}: 应当通过，实际 exit ${check_status}" >&2
    show_streams
    exit 1
  fi
  if ! grep -F -x -e "pr-size: ${total} 行" >/dev/null <<<"$check_out"; then
    echo "FAIL ${name}: 缺少计入行数（预期 ${total} 行）" >&2
    show_streams
    exit 1
  fi
  if [[ "$(count_marker "$check_out" '::notice::')" -ne 0 || "$(count_marker "$check_err" '::notice::')" -ne 0 ]]; then
    echo "FAIL ${name}: 低于 1000 行不应打印提醒" >&2
    show_streams
    exit 1
  fi
  local needle
  for needle in "$@"; do
    if ! grep -F -e "$needle" >/dev/null <<<"$check_out"; then
      echo "FAIL ${name}: 输出没有 ${needle}" >&2
      show_streams
      exit 1
    fi
  done
  echo "PASS ${name}"
}

expect_advisory() {
  local name=$1
  local dir=$2
  local base=$3
  local head=$4
  local total=$5
  shift 5
  local notice
  capture_check "$dir" "$base" "$head"
  if [[ "$check_status" -ne 0 ]]; then
    echo "FAIL ${name}: 应当通过，实际 exit ${check_status}" >&2
    show_streams
    exit 1
  fi
  if ! grep -F -x -e "pr-size: ${total} 行" >/dev/null <<<"$check_out"; then
    echo "FAIL ${name}: 缺少计入行数（预期 ${total} 行）" >&2
    show_streams
    exit 1
  fi
  notice="::notice::本 PR 计入 ${total} 行，较大。请确认只做一件事，且验收清单每一条都有对应测试。不设行数上限，质量由检查与独立审查把关。"
  if [[ "$(count_marker "$check_err" '::notice::')" -ne 0 ]]; then
    echo "FAIL ${name}: 错误输出中不应有 ::notice::" >&2
    show_streams
    exit 1
  fi
  if [[ "$(count_marker "$check_out" '::notice::')" -ne 1 ]]; then
    echo "FAIL ${name}: ::notice:: 应在正常输出中恰好出现一次" >&2
    show_streams
    exit 1
  fi
  if ! grep -F -x -e "$notice" >/dev/null <<<"$check_out"; then
    echo "FAIL ${name}: 缺少提醒" >&2
    show_streams
    exit 1
  fi
  if [[ "$(count_marker "$check_out" '::error::')" -ne 0 || "$(count_marker "$check_err" '::error::')" -ne 0 ]]; then
    echo "FAIL ${name}: 提醒不能是 error" >&2
    show_streams
    exit 1
  fi
  local needle
  for needle in "$@"; do
    if ! grep -F -e "$needle" >/dev/null <<<"$check_out"; then
      echo "FAIL ${name}: 输出没有 ${needle}" >&2
      show_streams
      exit 1
    fi
  done
  echo "PASS ${name}"
}

exact=$(new_repo)
write_lines "$exact/README.md" 1
commit "$exact" base
base_exact=$(git -C "$exact" rev-parse HEAD)
write_lines "$exact/src/lib.rs" 400
commit "$exact" add-400
head_exact=$(git -C "$exact" rev-parse HEAD)
expect_ok exact-400 "$exact" "$base_exact" "$head_exact" 400 "pr-size: 400 行  src/lib.rs  (+400 -0)"

over=$(new_repo)
write_lines "$over/README.md" 1
commit "$over" base
base_over=$(git -C "$over" rev-parse HEAD)
write_lines "$over/src/lib.rs" 401
commit "$over" add-401
head_over=$(git -C "$over" rev-parse HEAD)
expect_ok over-401 "$over" "$base_over" "$head_over" 401 "pr-size: 401 行  src/lib.rs  (+401 -0)"

ignored=$(new_repo)
write_lines "$ignored/README.md" 1
commit "$ignored" base
base_ignored=$(git -C "$ignored" rev-parse HEAD)
write_lines "$ignored/src/lib.rs" 400
write_lines "$ignored/Cargo.lock" 80
write_lines "$ignored/crates/foo/Cargo.lock" 90
write_lines "$ignored/supply-chain/audits.toml" 70
write_lines "$ignored/crates/bar/supply-chain/imports.lock" 60
commit "$ignored" add-ignored
head_ignored=$(git -C "$ignored" rev-parse HEAD)
expect_ok ignore-generated "$ignored" "$base_ignored" "$head_ignored" 400 \
  "pr-size: 400 行  src/lib.rs  (+400 -0)" \
  "pr-size: 已忽略  Cargo.lock" \
  "pr-size: 已忽略  crates/foo/Cargo.lock" \
  "pr-size: 已忽略  supply-chain/audits.toml" \
  "pr-size: 已忽略  crates/bar/supply-chain/imports.lock"

binary=$(new_repo)
write_lines "$binary/README.md" 1
commit "$binary" base
base_binary=$(git -C "$binary" rev-parse HEAD)
write_lines "$binary/src/lib.rs" 400
printf 'a\0b\1c' >"$binary/blob.bin"
commit "$binary" add-binary
head_binary=$(git -C "$binary" rev-parse HEAD)
expect_ok binary-uncounted "$binary" "$base_binary" "$head_binary" 400 \
  "pr-size: 400 行  src/lib.rs  (+400 -0)" \
  "pr-size: 二进制，不计入行数  blob.bin"

binary_over=$(new_repo)
write_lines "$binary_over/README.md" 1
commit "$binary_over" base
base_binary_over=$(git -C "$binary_over" rev-parse HEAD)
write_lines "$binary_over/src/lib.rs" 401
printf 'a\0b\1c' >"$binary_over/blob.bin"
commit "$binary_over" add-binary-over
head_binary_over=$(git -C "$binary_over" rev-parse HEAD)
expect_ok binary-over "$binary_over" "$base_binary_over" "$head_binary_over" 401 \
  "pr-size: 401 行  src/lib.rs  (+401 -0)" \
  "pr-size: 二进制，不计入行数  blob.bin"
if grep -E 'pr-size: 40[0-9]+ 行  blob.bin' >/dev/null <<<"$(run_check "$binary_over" "$base_binary_over" "$head_binary_over" || true)"; then
  echo "FAIL binary-over: 二进制不应计入按文件行数" >&2
  exit 1
fi

counted_note=$(new_repo)
write_lines "$counted_note/README.md" 1
commit "$counted_note" base
base_note=$(git -C "$counted_note" rev-parse HEAD)
write_lines "$counted_note/docs/supply-chain-notes.md" 10
commit "$counted_note" add-notes
head_note=$(git -C "$counted_note" rev-parse HEAD)
expect_ok not-supply-chain-dir "$counted_note" "$base_note" "$head_note" 10 \
  "pr-size: 10 行  docs/supply-chain-notes.md  (+10 -0)"

rename_only=$(new_repo)
write_lines "$rename_only/src/old.rs" 100
commit "$rename_only" base
base_rename=$(git -C "$rename_only" rev-parse HEAD)
git -C "$rename_only" mv -- src/old.rs src/new.rs
commit "$rename_only" rename
head_rename=$(git -C "$rename_only" rev-parse HEAD)
expect_ok rename-only "$rename_only" "$base_rename" "$head_rename" 0 \
  "pr-size: 0 行  src/{old.rs => new.rs}  (+0 -0)"

rename_edit=$(new_repo)
write_lines "$rename_edit/src/old.rs" 100
commit "$rename_edit" base
base_edit=$(git -C "$rename_edit" rev-parse HEAD)
git -C "$rename_edit" mv -- src/old.rs src/new.rs
printf 'line-101\nline-102\nline-103\n' >>"$rename_edit/src/new.rs"
commit "$rename_edit" rename-edit
head_edit=$(git -C "$rename_edit" rev-parse HEAD)
expect_ok rename-edit "$rename_edit" "$base_edit" "$head_edit" 3 \
  "pr-size: 3 行  src/{old.rs => new.rs}  (+3 -0)"

deleted=$(new_repo)
write_lines "$deleted/src/gone.rs" 25
commit "$deleted" base
base_del=$(git -C "$deleted" rev-parse HEAD)
rm -- "$deleted/src/gone.rs"
commit "$deleted" delete
head_del=$(git -C "$deleted" rev-parse HEAD)
expect_ok delete-file "$deleted" "$base_del" "$head_del" 25 \
  "pr-size: 25 行  src/gone.rs  (+0 -25)"

under=$(new_repo)
write_lines "$under/README.md" 1
commit "$under" base
base_under=$(git -C "$under" rev-parse HEAD)
write_lines "$under/src/lib.rs" 999
write_lines "$under/Cargo.lock" 50
write_lines "$under/supply-chain/audits.toml" 40
commit "$under" add-999
head_under=$(git -C "$under" rev-parse HEAD)
expect_ok under-999 "$under" "$base_under" "$head_under" 999 \
  "pr-size: 999 行  src/lib.rs  (+999 -0)" \
  "pr-size: 已忽略  Cargo.lock" \
  "pr-size: 已忽略  supply-chain/audits.toml"

advisory=$(new_repo)
write_lines "$advisory/README.md" 1
commit "$advisory" base
base_advisory=$(git -C "$advisory" rev-parse HEAD)
write_lines "$advisory/src/lib.rs" 1000
write_lines "$advisory/Cargo.lock" 10
commit "$advisory" add-1000
head_advisory=$(git -C "$advisory" rev-parse HEAD)
expect_advisory advisory-1000 "$advisory" "$base_advisory" "$head_advisory" 1000 \
  "pr-size: 1000 行  src/lib.rs  (+1000 -0)" \
  "pr-size: 已忽略  Cargo.lock"

advisory_over=$(new_repo)
write_lines "$advisory_over/README.md" 1
commit "$advisory_over" base
base_advisory_over=$(git -C "$advisory_over" rev-parse HEAD)
write_lines "$advisory_over/src/lib.rs" 1001
commit "$advisory_over" add-1001
head_advisory_over=$(git -C "$advisory_over" rev-parse HEAD)
expect_advisory advisory-1001 "$advisory_over" "$base_advisory_over" "$head_advisory_over" 1001 \
  "pr-size: 1001 行  src/lib.rs  (+1001 -0)"

if ! awk '
  $0 ~ /^  pr-size:/ { in_job = 1; next }
  in_job && $0 ~ /^  [A-Za-z0-9_-]+:/ { in_job = 0 }
  in_job && $0 ~ /^    if: github.event_name == '\''pull_request'\''$/ { found = 1 }
  END { exit !found }
' "$root/.github/workflows/rust.yml"; then
  echo "FAIL workflow: pr-size 必须只在 pull_request 上运行" >&2
  exit 1
fi
if ! grep -F -e 'bash .burncloud-ci/scripts/check-pr-size.sh' >/dev/null "$root/.github/workflows/rust.yml"; then
  echo "FAIL workflow: rust.yml 没有调用 check-pr-size.sh" >&2
  exit 1
fi
echo "PASS workflow-pull-request-only"
