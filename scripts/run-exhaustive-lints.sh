#!/usr/bin/env bash
set -euo pipefail

wd=$(python3 -c 'import posixpath, sys; print(posixpath.normpath(sys.argv[1]))' "${WORKING_DIRECTORY:-.}")
case "$wd" in /* | .. | ../*) echo "exhaustive: 工作区路径非法（绝对路径或越出仓库根）: ${WORKING_DIRECTORY:-.}" >&2; exit 1 ;; esac
mode=${SEMVER_BASELINE:-auto}
base_sha=${BASE_SHA:-}

if [[ "$mode" == "auto" ]]; then
  if [[ -n "$base_sha" ]]; then
    mode=base
  else
    mode=tag
  fi
fi

rev=""
case "$mode" in
  base)
    if [[ -z "$base_sha" ]]; then
      echo "exhaustive: baseline=base，但当前事件没有 pull request 的 base sha。" >&2
      exit 1
    fi
    rev=$base_sha
    ;;
  tag)
    rev=$(git tag --list 'v*' --sort=-v:refname | head -n 1 || true)
    if [[ -z "$rev" ]]; then
      rev=$(git tag --sort=-creatordate | head -n 1 || true)
    fi
    if [[ -z "$rev" ]]; then
      if [[ "${SEMVER_BASELINE:-auto}" == "auto" ]]; then
        echo "exhaustive: 没有 pull request base，也没有 tag，跳过。"
        exit 0
      fi
      echo "exhaustive: baseline=tag，但仓库没有任何 tag。" >&2
      exit 1
    fi
    ;;
  *)
    rev=$mode
    ;;
esac

if ! git rev-parse --verify --quiet "${rev}^{commit}" >/dev/null; then
  echo "exhaustive: 无法解析基线 ${rev}。需要完整 git 历史。" >&2
  exit 1
fi

if [[ "$wd" == "." || -z "$wd" ]]; then
  manifest=Cargo.toml
else
  manifest=${wd}/Cargo.toml
fi

if [[ ! -f "$manifest" ]]; then
  echo "exhaustive: ${manifest} 不存在。" >&2
  exit 1
fi

tmp=$(mktemp -d)
baseline_wt=""
cleanup() {
  status=$?
  if [[ -n "$baseline_wt" ]]; then
    git worktree remove --force "$baseline_wt" >/dev/null 2>&1 || true
    git worktree prune >/dev/null 2>&1 || true
  fi
  rm -rf "$tmp"
  exit "$status"
}
trap cleanup EXIT

list_libs() {
  local workspace=$1
  local out=$2
  (
    cd "$workspace"
    cargo metadata --format-version 1 --no-deps --offline
  ) >"$tmp/meta.json"
  python3 - "$tmp/meta.json" "$out" <<'PY'
import json
import sys
from pathlib import Path

kinds = {"lib", "rlib", "dylib", "cdylib", "staticlib"}
meta = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
members = set(meta["workspace_members"])
names = []
for package in meta["packages"]:
    if package["id"] not in members:
        continue
    for target in package["targets"]:
        if kinds.intersection(target["kind"]):
            names.append(package["name"])
            break
names = sorted(set(names))
Path(sys.argv[2]).write_text("".join(f"{name}\n" for name in names), encoding="utf-8")
PY
}

list_libs "$wd" "$tmp/current.txt"

baseline_missing=0
if ! git cat-file -e "${rev}:${manifest}" 2>/dev/null; then
  baseline_missing=1
  echo "exhaustive: 基线 ${rev} 上不存在 ${manifest}，视为新 crate。"
fi

echo "exhaustive: 当前库包: $(tr '\n' ' ' <"$tmp/current.txt")"

new=()
if [[ "$baseline_missing" -eq 1 ]]; then
  while IFS= read -r name || [[ -n "$name" ]]; do
    [[ -z "$name" ]] && continue
    new+=("$name")
  done <"$tmp/current.txt"
else
  baseline_wt="${tmp}/baseline"
  git worktree add --quiet --detach "$baseline_wt" "$rev"
  list_libs "${baseline_wt}/${wd}" "$tmp/baseline.txt"

  echo "exhaustive: 基线库包: $(tr '\n' ' ' <"$tmp/baseline.txt")"

  while IFS= read -r name || [[ -n "$name" ]]; do
    [[ -z "$name" ]] && continue
    if grep -Fxq -- "$name" "$tmp/baseline.txt"; then
      continue
    fi
    new+=("$name")
  done <"$tmp/current.txt"
fi

if [[ ${#new[@]} -eq 0 ]]; then
  if [[ "$baseline_missing" -eq 1 ]]; then
    echo "exhaustive: 基线没有 ${manifest}，视为新 crate，但当前没有库包，无需检查。"
  else
    echo "exhaustive: 没有新增库包，跳过。"
  fi
  exit 0
fi

echo "exhaustive: 新增库包: ${new[*]}"
for name in "${new[@]}"; do
  echo "exhaustive: --package ${name}"
  (
    cd "$wd"
    cargo clippy --locked --package "$name" --lib --all-features -- -F clippy::exhaustive_enums -F clippy::exhaustive_structs
  )
  echo "exhaustive: ${name} 通过。"
done
