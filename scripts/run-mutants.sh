#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "usage: run-mutants.sh WORKDIR" >&2
  exit 2
fi

wd=$1
if [[ ! -d "$wd" ]]; then
  echo "cargo-mutants: 目录不存在: ${wd}" >&2
  exit 1
fi
wd=$(cd "$wd" && pwd)
if [[ ! -f "$wd/Cargo.toml" ]]; then
  echo "cargo-mutants: 已开启，但工作目录没有 Cargo.toml: ${wd}" >&2
  exit 1
fi

shard=${SHARD:-}
shard_count=${SHARD_COUNT:-}
if [[ ! "$shard" =~ ^(0|[1-9][0-9]*)$ ]]; then
  echo "cargo-mutants: SHARD 必须是非负整数，实际为 '${shard}'。" >&2
  exit 1
fi
if [[ ! "$shard_count" =~ ^[1-9][0-9]*$ ]]; then
  echo "cargo-mutants: SHARD_COUNT 必须是正整数，实际为 '${shard_count}'。" >&2
  exit 1
fi
if (( shard >= shard_count )); then
  echo "cargo-mutants: SHARD (${shard}) 必须小于 SHARD_COUNT (${shard_count})。" >&2
  exit 1
fi

if [[ "${POSTGRES:-}" != "true" ]]; then
  unset DATABASE_URL
fi

cd "$wd"
shard_spec="${shard}/${shard_count}"
args=(mutants --timeout 120 --sharding round-robin --shard "$shard_spec")

if [[ "${EVENT_NAME:-}" == "pull_request" && -n "${BASE_SHA:-}" && "${BASE_SHA:-}" != "null" ]]; then
  if [[ -z "${RUNNER_TEMP:-}" ]]; then
    echo "cargo-mutants: pull request 模式下缺少 RUNNER_TEMP。" >&2
    exit 1
  fi
  diff_file="${RUNNER_TEMP}/pr-shard-${shard}.diff"
  git diff --relative "$BASE_SHA" -- . > "$diff_file"
  echo "cargo-mutants: pull request，使用 --in-diff（分片 ${shard_spec}，策略 round-robin）。"
  cargo "${args[@]}" --in-diff "$diff_file"
else
  echo "cargo-mutants: 非 pull request，检查全部突变（分片 ${shard_spec}，策略 round-robin）。"
  # Router 的长任务逐项记录完成进度，不输出各次测试的原始日志。
  if [[ "$shard_count" == 32 ]]; then
    args+=(--caught --unviable)
  fi
  cargo "${args[@]}"
fi
