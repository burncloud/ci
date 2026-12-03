#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
resolve=$root/scripts/resolve-pr-base.sh
check_size=$root/scripts/check-pr-size.sh

tmp_root=$(mktemp -d)
trap 'rm -rf -- "$tmp_root"' EXIT

cfg=${tmp_root}/gitconfig
export GIT_CONFIG_GLOBAL=$cfg
export GIT_CONFIG_NOSYSTEM=1
git config --global diff.renames false

new_repo_pair() {
  local name=$1
  local pair_dir="${tmp_root}/${name}"
  local origin_dir="${pair_dir}/origin.git"
  local work_dir="${pair_dir}/work"
  mkdir -p -- "$pair_dir"
  git init -q --bare -b main "$origin_dir"
  git init -q -b main "$work_dir"
  git -C "$work_dir" config user.name test
  git -C "$work_dir" config user.email test@example.com
  git -C "$work_dir" remote add origin "$origin_dir"
  printf '%s\n' "$work_dir"
}

commit() {
  local dir=$1
  local msg=$2
  git -C "$dir" add -A
  GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' \
    git -C "$dir" commit -q --allow-empty -m "$msg"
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

push_and_fetch() {
  local dir=$1
  local branch=$2
  git -C "$dir" push -q origin "refs/heads/${branch}:refs/heads/${branch}"
  git -C "$dir" fetch -q --no-tags origin "+refs/heads/${branch}:refs/remotes/origin/${branch}"
}

capture_resolve() {
  local err_file
  err_file=$(mktemp "${tmp_root}/resolve-err.XXXXXX")
  res_status=0
  res_out=$(bash "$resolve" "$@" 2>"$err_file") || res_status=$?
  res_err=$(cat -- "$err_file")
  rm -f -- "$err_file"
}

capture_size() {
  local dir=$1
  local base=$2
  local head=$3
  local err_file
  err_file=$(mktemp "${tmp_root}/size-err.XXXXXX")
  size_status=0
  size_out=$(bash "$check_size" "$base" "$head" "$dir" 2>"$err_file") || size_status=$?
  size_err=$(cat -- "$err_file")
  rm -f -- "$err_file"
}

expect_resolve_ok() {
  local name=$1
  local want_sha=$2
  shift 2
  capture_resolve "$@"
  if [[ "$res_status" -ne 0 ]]; then
    echo "FAIL ${name}: 应当退出 0，实际 exit ${res_status}" >&2
    printf 'stdout: %s\nstderr: %s\n' "$res_out" "$res_err" >&2
    exit 1
  fi
  if [[ "$res_out" != "$want_sha" ]]; then
    echo "FAIL ${name}: 预期 sha ${want_sha}，实际 ${res_out}" >&2
    printf 'stderr: %s\n' "$res_err" >&2
    exit 1
  fi
  if [[ -n "$res_err" ]]; then
    echo "FAIL ${name}: 成功时 stderr 应为空" >&2
    printf 'stderr: %s\n' "$res_err" >&2
    exit 1
  fi
  echo "PASS ${name}"
}

expect_resolve_fail() {
  local name=$1
  local want_exit=$2
  local needle=$3
  shift 3
  capture_resolve "$@"
  if [[ "$res_status" -ne "$want_exit" ]]; then
    echo "FAIL ${name}: 预期 exit ${want_exit}，实际 exit ${res_status}" >&2
    printf 'stdout: %s\nstderr: %s\n' "$res_out" "$res_err" >&2
    exit 1
  fi
  if [[ -n "$res_out" ]]; then
    echo "FAIL ${name}: 失败时 stdout 必须为空，实际输出 ${res_out}" >&2
    printf 'stderr: %s\n' "$res_err" >&2
    exit 1
  fi
  if ! grep -F -e "$needle" >/dev/null <<<"$res_err"; then
    echo "FAIL ${name}: stderr 缺少 ${needle}" >&2
    printf 'stderr: %s\n' "$res_err" >&2
    exit 1
  fi
  echo "PASS ${name}"
}

expect_size() {
  local name=$1
  local want_exit=$2
  local dir=$3
  local base=$4
  local head=$5
  local want_total=$6
  local must_have=$7
  shift 7
  capture_size "$dir" "$base" "$head"
  if [[ "$size_status" -ne "$want_exit" ]]; then
    echo "FAIL ${name}: check-pr-size 预期 exit ${want_exit}，实际 exit ${size_status}" >&2
    printf 'stdout: %s\nstderr: %s\n' "$size_out" "$size_err" >&2
    exit 1
  fi
  if ! grep -F -x -e "pr-size: ${want_total} 行" >/dev/null <<<"$size_out"; then
    echo "FAIL ${name}: 预期计入 ${want_total} 行" >&2
    printf 'stdout: %s\nstderr: %s\n' "$size_out" "$size_err" >&2
    exit 1
  fi
  if [[ -n "$must_have" ]] && ! grep -F -e "$must_have" >/dev/null <<<"$size_out"; then
    echo "FAIL ${name}: 输出缺少 ${must_have}" >&2
    printf 'stdout: %s\n' "$size_out" >&2
    exit 1
  fi
  local forbidden
  for forbidden in "$@"; do
    if grep -F -e "$forbidden" >/dev/null <<<"$size_out"; then
      echo "FAIL ${name}: 输出不应包含 ${forbidden}" >&2
      printf 'stdout: %s\n' "$size_out" >&2
      exit 1
    fi
  done
  echo "PASS ${name}"
}

# (a) 非 stack PR：冻结 base 等于当前目标分支尖端，结果与以前一致
non_stack=$(new_repo_pair non-stack)
write_lines "$non_stack/README.md" 1
commit "$non_stack" base
m0=$(git -C "$non_stack" rev-parse HEAD)
push_and_fetch "$non_stack" main

git -C "$non_stack" checkout -q -b feat/non-stack "$m0"
write_lines "$non_stack/src/feat.rs" 35
commit "$non_stack" add-feat
f1=$(git -C "$non_stack" rev-parse HEAD)

expect_resolve_ok non-stack-same-tip "$m0" main "$m0" "$f1" "$non_stack"
actual_non_stack=$res_out
capture_size "$non_stack" "$m0" "$f1"
frozen_size_out=$size_out
expect_size non-stack-size 0 "$non_stack" "$actual_non_stack" "$f1" 35 "pr-size: 35 行  src/feat.rs  (+35 -0)"
if [[ "$size_out" != "$frozen_size_out" ]]; then
  echo "FAIL non-stack-identical: 与冻结 base 计数输出不一致" >&2
  exit 1
fi
echo "PASS non-stack-identical"

# 省略可选 [repo] 参数时默认使用当前工作目录
cwd_out=$(cd -- "$non_stack" && bash "$resolve" main "$m0" "$f1")
if [[ "$cwd_out" != "$m0" ]]; then
  echo "FAIL default-repo-cwd: 预期 ${m0}，实际 ${cwd_out}" >&2
  exit 1
fi
echo "PASS default-repo-cwd"

# 目标分支前进后，仍返回 merge-base (m0) 而非直接返回 origin/main 尖端 (m1)
git -C "$non_stack" checkout -q main
write_lines "$non_stack/docs/unrelated.md" 50
commit "$non_stack" main-advance
m1=$(git -C "$non_stack" rev-parse HEAD)
push_and_fetch "$non_stack" main
if [[ "$m1" == "$m0" ]]; then
  echo "FAIL non-stack-main-advanced: m1 应不同于 m0" >&2
  exit 1
fi
expect_resolve_ok non-stack-main-advanced "$m0" main "$m0" "$f1" "$non_stack"
expect_size non-stack-main-advanced-size 0 "$non_stack" "$res_out" "$f1" 35 \
  "pr-size: 35 行  src/feat.rs  (+35 -0)" "docs/unrelated.md"

# 带斜杠的目标分支名（如 release/v1）
git -C "$non_stack" checkout -q -b release/v1 "$m0"
write_lines "$non_stack/RELEASE.md" 3
commit "$non_stack" release-base
rel_base=$(git -C "$non_stack" rev-parse HEAD)
push_and_fetch "$non_stack" release/v1
git -C "$non_stack" checkout -q -b feat/on-release "$rel_base"
write_lines "$non_stack/src/patch.rs" 12
commit "$non_stack" release-patch
rel_head=$(git -C "$non_stack" rev-parse HEAD)
expect_resolve_ok slash-target-branch "$rel_base" release/v1 "$m0" "$rel_head" "$non_stack"

# (b1) stack + squash 合并：下层 squash 进 main、上层 rebase 到新 main，但冻结 sha 仍是旧下层尖端
squash=$(new_repo_pair stack-squash)
write_lines "$squash/README.md" 1
commit "$squash" base
sq_m0=$(git -C "$squash" rev-parse HEAD)
push_and_fetch "$squash" main

git -C "$squash" checkout -q -b lower "$sq_m0"
write_lines "$squash/src/lower.rs" 900
commit "$squash" add-lower
sq_l1=$(git -C "$squash" rev-parse HEAD)

git -C "$squash" checkout -q -b upper "$sq_l1"
write_lines "$squash/src/upper.rs" 200
commit "$squash" add-upper

git -C "$squash" checkout -q main
git -C "$squash" merge -q --squash lower
commit "$squash" squash-lower
sq_s1=$(git -C "$squash" rev-parse HEAD)

GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' \
  git -C "$squash" rebase -q --onto "$sq_s1" "$sq_l1" upper
sq_u1=$(git -C "$squash" rev-parse upper)

git -C "$squash" checkout -q main
write_lines "$squash/docs/after.md" 60
commit "$squash" after-squash
sq_m2=$(git -C "$squash" rev-parse HEAD)
git -C "$squash" push -q origin refs/heads/main:refs/heads/main

# 先验证脚本只做本地计算不自行 fetch，以及单分支 fetch refspec 下显式 refspec 可刷新 origin/main
git -C "$squash" config remote.origin.fetch "+refs/heads/unrelated:refs/remotes/origin/unrelated"
git -C "$squash" update-ref refs/remotes/origin/main "$sq_m0"
git -C "$squash" checkout -q --detach "$sq_u1"
git -C "$squash" branch -f main "$sq_m0"
expect_resolve_ok stack-squash-local-only-before-fetch "$sq_m0" main "$sq_l1" "$sq_u1" "$squash"

git -C "$squash" fetch -q --no-tags origin "+refs/heads/main:refs/remotes/origin/main"
# 本地同名分支 refs/heads/origin/main 不应遮蔽 refs/remotes/origin/main
git -C "$squash" branch -f origin/main "$sq_m0"

# 反证：用冻结 base (sq_l1) 会把下层 900 行算进去，共 1100 行导致误报 exit 1
expect_size stack-squash-frozen-over 1 "$squash" "$sq_l1" "$sq_u1" 1100 \
  "pr-size: 900 行  src/lower.rs  (+900 -0)"

# 实际 base 应为 sq_s1（既不是旧下层尖端 sq_l1，也不是旧 main sq_m0，也不是新 main 尖端 sq_m2）
expect_resolve_ok stack-squash-resolve "$sq_s1" main "$sq_l1" "$sq_u1" "$squash"
sq_actual=$res_out
if [[ "$sq_actual" == "$sq_l1" || "$sq_actual" == "$sq_m0" || "$sq_actual" == "$sq_m2" ]]; then
  echo "FAIL stack-squash-distinct: 实际 base ${sq_actual} 不应等于冻结 base 或未取 merge-base 的尖端" >&2
  exit 1
fi
expect_size stack-squash-size 0 "$squash" "$sq_actual" "$sq_u1" 200 \
  "pr-size: 200 行  src/upper.rs  (+200 -0)" "src/lower.rs" "docs/after.md"

# (b2) stack + merge commit（上层已 rebase 到新 merge commit，冻结 sha 仍是旧下层尖端）
merge_repo=$(new_repo_pair stack-merge)
write_lines "$merge_repo/README.md" 1
commit "$merge_repo" base
mg_m0=$(git -C "$merge_repo" rev-parse HEAD)
push_and_fetch "$merge_repo" main

git -C "$merge_repo" checkout -q -b lower "$mg_m0"
write_lines "$merge_repo/src/lower.rs" 400
commit "$merge_repo" add-lower
mg_l1=$(git -C "$merge_repo" rev-parse HEAD)

git -C "$merge_repo" checkout -q -b upper "$mg_l1"
write_lines "$merge_repo/src/upper.rs" 200
commit "$merge_repo" add-upper

git -C "$merge_repo" checkout -q main
write_lines "$merge_repo/src/side.rs" 150
commit "$merge_repo" main-side
mg_side=$(git -C "$merge_repo" rev-parse HEAD)
GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' \
  git -C "$merge_repo" merge -q --no-ff -m merge-lower lower
mg_m1=$(git -C "$merge_repo" rev-parse HEAD)

GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' \
  git -C "$merge_repo" rebase -q --onto "$mg_m1" "$mg_l1" upper
mg_u1=$(git -C "$merge_repo" rev-parse upper)

git -C "$merge_repo" checkout -q main
write_lines "$merge_repo/docs/after.md" 60
commit "$merge_repo" after-merge
mg_m2=$(git -C "$merge_repo" rev-parse HEAD)
push_and_fetch "$merge_repo" main

# 反证：用冻结的旧下层尖端 mg_l1 会多算进 main 上的 src/side.rs（350 行）
expect_size stack-merge-frozen-extra 0 "$merge_repo" "$mg_l1" "$mg_u1" 350 \
  "pr-size: 150 行  src/side.rs  (+150 -0)"

expect_resolve_ok stack-merge-resolve "$mg_m1" main "$mg_l1" "$mg_u1" "$merge_repo"
mg_actual=$res_out
if [[ "$mg_actual" == "$mg_l1" || "$mg_actual" == "$mg_side" || "$mg_actual" == "$mg_m2" ]]; then
  echo "FAIL stack-merge-distinct: 实际 base ${mg_actual} 不正确" >&2
  exit 1
fi
expect_size stack-merge-size 0 "$merge_repo" "$mg_actual" "$mg_u1" 200 \
  "pr-size: 200 行  src/upper.rs  (+200 -0)" "src/lower.rs" "src/side.rs" "docs/after.md"

# (b3) stack + merge commit（上层未 rebase，冻结 sha 是合并前的旧 main）
merge_unrebased=$(new_repo_pair stack-merge-unrebased)
write_lines "$merge_unrebased/README.md" 1
commit "$merge_unrebased" base
mu_m0=$(git -C "$merge_unrebased" rev-parse HEAD)
push_and_fetch "$merge_unrebased" main

git -C "$merge_unrebased" checkout -q -b lower "$mu_m0"
write_lines "$merge_unrebased/src/lower.rs" 900
commit "$merge_unrebased" add-lower
mu_l1=$(git -C "$merge_unrebased" rev-parse HEAD)

git -C "$merge_unrebased" checkout -q -b upper "$mu_l1"
write_lines "$merge_unrebased/src/upper.rs" 200
commit "$merge_unrebased" add-upper
mu_u1=$(git -C "$merge_unrebased" rev-parse HEAD)

git -C "$merge_unrebased" checkout -q main
GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' \
  git -C "$merge_unrebased" merge -q --no-ff -m merge-lower lower
write_lines "$merge_unrebased/docs/after.md" 60
commit "$merge_unrebased" after-merge
push_and_fetch "$merge_unrebased" main

expect_size stack-merge-unrebased-frozen-over 1 "$merge_unrebased" "$mu_m0" "$mu_u1" 1100 \
  "pr-size: 900 行  src/lower.rs  (+900 -0)"
expect_resolve_ok stack-merge-unrebased-resolve "$mu_l1" main "$mu_m0" "$mu_u1" "$merge_unrebased"
expect_size stack-merge-unrebased-size 0 "$merge_unrebased" "$res_out" "$mu_u1" 200 \
  "pr-size: 200 行  src/upper.rs  (+200 -0)" "src/lower.rs" "docs/after.md"

# (c) 目标分支不存在、无 merge-base、参数/提交/目录非法时非零退出且不输出 sha，不得回退到冻结 sha
expect_resolve_fail missing-target-branch 1 "origin/no-such-branch" \
  no-such-branch "$m0" "$f1" "$non_stack"
if ! grep -F -e "不回退到冻结 base" >/dev/null <<<"$res_err"; then
  echo "FAIL missing-target-branch-msg: 应明确说明不回退到冻结 base" >&2
  exit 1
fi
echo "PASS missing-target-branch-msg"

orphan=$(new_repo_pair orphan)
write_lines "$orphan/README.md" 1
commit "$orphan" main-base
or_m0=$(git -C "$orphan" rev-parse HEAD)
push_and_fetch "$orphan" main
git -C "$orphan" checkout -q --orphan independent
git -C "$orphan" rm -q -rf -- .
write_lines "$orphan/src/alone.rs" 5
commit "$orphan" orphan-commit
or_head=$(git -C "$orphan" rev-parse HEAD)
expect_resolve_fail no-merge-base 1 "merge-base" \
  main "$or_m0" "$or_head" "$orphan"
if ! grep -F -e "不回退到冻结 base" >/dev/null <<<"$res_err"; then
  echo "FAIL no-merge-base-msg: 应明确说明不回退到冻结 base" >&2
  exit 1
fi
echo "PASS no-merge-base-msg"

expect_resolve_fail missing-head 1 "找不到 head 提交" \
  main "$m0" 0000000000000000000000000000000000000000 "$non_stack"
expect_resolve_fail empty-base-ref 1 "无法确定目标分支" \
  "" "$m0" "$f1" "$non_stack"
expect_resolve_fail null-base-ref 1 "无法确定目标分支" \
  null "$m0" "$f1" "$non_stack"
expect_resolve_fail invalid-base-ref-dotdot 1 "目标分支名无效" \
  "../tags/v1" "$m0" "$f1" "$non_stack"
expect_resolve_fail invalid-base-ref-dash 1 "目标分支名无效" \
  "-bad" "$m0" "$f1" "$non_stack"
expect_resolve_fail empty-head 1 "无法确定 diff 的 head" \
  main "$m0" "" "$non_stack"
expect_resolve_fail null-head 1 "无法确定 diff 的 head" \
  main "$m0" null "$non_stack"
expect_resolve_fail dash-head 1 "head 提交无效" \
  main "$m0" "--all" "$non_stack"
expect_resolve_fail missing-repo-dir 1 "找不到仓库目录" \
  main "$m0" "$f1" "${tmp_root}/does-not-exist"
plain_dir="${tmp_root}/not-git"
mkdir -p -- "$plain_dir"
expect_resolve_fail not-a-git-repo 1 "不是 git 仓库" \
  main "$m0" "$f1" "$plain_dir"
expect_resolve_fail wrong-argc-0 2 "usage: resolve-pr-base.sh"
expect_resolve_fail wrong-argc-2 2 "usage: resolve-pr-base.sh" main "$m0"
expect_resolve_fail wrong-argc-5 2 "usage: resolve-pr-base.sh" main "$m0" "$f1" "$non_stack" extra

# (d) 冻结 sha 无效但目标分支正常时仍按目标分支算
for bad_frozen in \
  "0000000000000000000000000000000000000000" \
  "not-a-sha" \
  "" \
  "null" \
  "--bad-flag"; do
  label=${bad_frozen:-empty}
  expect_resolve_ok "invalid-frozen-${label}" "$m0" main "$bad_frozen" "$f1" "$non_stack"
done

# 工作流静态断言：pr-size job 通过 env 传 BASE_REF、不内插表达式、拉取目标分支并调用 resolve-pr-base.sh
pr_size_job=$(awk '
  $0 ~ /^  pr-size:/ { in_job = 1 }
  in_job && $0 ~ /^  [A-Za-z0-9_-]+:/ && $0 !~ /^  pr-size:/ { in_job = 0 }
  in_job { print }
' "$root/.github/workflows/rust.yml")

if [[ -z "$pr_size_job" ]]; then
  echo "FAIL workflow-pr-size: rust.yml 缺少 pr-size job" >&2
  exit 1
fi
for needle in \
  "BASE_REF: \${{ github.event.pull_request.base.ref }}" \
  "git fetch --no-tags origin" \
  "+refs/heads/\${BASE_REF}:refs/remotes/origin/\${BASE_REF}" \
  "bash .burncloud-ci/scripts/resolve-pr-base.sh \"\$BASE_REF\" \"\$BASE_SHA\" \"\$HEAD_SHA\"" \
  "BASE_SHA: \${{ steps.base.outputs.sha }}" \
  "冻结 base" \
  "实际 base"; do
  if ! grep -F -e "$needle" >/dev/null <<<"$pr_size_job"; then
    echo "FAIL workflow-pr-size: pr-size job 缺少 ${needle}" >&2
    exit 1
  fi
done
if awk '
  $0 ~ /^  pr-size:/ { in_job = 1; next }
  in_job && $0 ~ /^  [A-Za-z0-9_-]+:/ { in_job = 0; in_run = 0 }
  !in_job { next }
  in_run {
    if ($0 ~ /^[[:space:]]*$/) { next }
    match($0, /^[ ]*/)
    if (RLENGTH <= run_indent) {
      in_run = 0
    } else {
      if (index($0, "${{") > 0) { bad = 1 }
      next
    }
  }
  $0 ~ /^[ ]*run:[ ]*\|/ {
    match($0, /^[ ]*/)
    run_indent = RLENGTH
    in_run = 1
    next
  }
  $0 ~ /^[ ]*run:/ && index($0, "${{") > 0 { bad = 1 }
  END { exit !bad }
' "$root/.github/workflows/rust.yml"; then
  echo "FAIL workflow-no-expr-in-run: pr-size 的 run 脚本不得直接内插 \${{ }}" >&2
  exit 1
fi
echo "PASS workflow-pr-size"
