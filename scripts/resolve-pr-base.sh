#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "usage: resolve-pr-base.sh <base-ref> <frozen-base-sha> <head-sha> [repo]" >&2
}

if [[ $# -lt 3 || $# -gt 4 ]]; then
  usage
  exit 2
fi

base_ref=$1
frozen_base=$2
head_sha=$3
repo=${4:-.}
frozen_label=${frozen_base:-<空>}

if [[ ! -d "$repo" ]]; then
  echo "pr-size: 找不到仓库目录 ${repo}，拒绝放行。" >&2
  exit 1
fi
repo=$(cd -- "$repo" && pwd)

if ! git -C "$repo" rev-parse --git-dir >/dev/null 2>&1; then
  echo "pr-size: ${repo} 不是 git 仓库，拒绝放行。" >&2
  exit 1
fi

if [[ -z "$base_ref" || "$base_ref" == "null" ]]; then
  echo "pr-size: 无法确定目标分支，拒绝放行（不回退到冻结 base ${frozen_label}）。" >&2
  exit 1
fi
if [[ "$base_ref" == -* ]] || ! git -C "$repo" check-ref-format "refs/heads/${base_ref}" >/dev/null 2>&1; then
  echo "pr-size: 目标分支名无效 ${base_ref}，拒绝放行（不回退到冻结 base ${frozen_label}）。" >&2
  exit 1
fi

if [[ -z "$head_sha" || "$head_sha" == "null" ]]; then
  echo "pr-size: 无法确定 diff 的 head，拒绝放行。" >&2
  exit 1
fi
if [[ "$head_sha" == -* ]]; then
  echo "pr-size: head 提交无效 ${head_sha}，拒绝放行。" >&2
  exit 1
fi

remote_ref="refs/remotes/origin/${base_ref}"
if ! target_tip=$(git -C "$repo" rev-parse --verify --quiet "${remote_ref}^{commit}") || [[ -z "$target_tip" ]]; then
  echo "pr-size: 找不到目标分支尖端 origin/${base_ref}，拒绝放行（不回退到冻结 base ${frozen_label}）。" >&2
  exit 1
fi

if ! head_commit=$(git -C "$repo" rev-parse --verify --quiet "${head_sha}^{commit}") || [[ -z "$head_commit" ]]; then
  echo "pr-size: 找不到 head 提交 ${head_sha}，拒绝放行。" >&2
  exit 1
fi

if ! actual_base=$(git -C "$repo" merge-base "$target_tip" "$head_commit") || [[ -z "$actual_base" ]]; then
  echo "pr-size: 无法计算 origin/${base_ref} (${target_tip}) 与 head (${head_commit}) 的 merge-base，拒绝放行（不回退到冻结 base ${frozen_label}）。" >&2
  exit 1
fi

printf '%s\n' "$actual_base"
