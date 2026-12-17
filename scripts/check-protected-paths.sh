#!/usr/bin/env bash
# 只根据调用方给出的路径列表和 Cargo.toml 文本判断，不读取 git 工作区。
set -euo pipefail

print_defaults() {
  cat <<'EOF'
.github/
.cargo/
vendor/
contracts/
supply-chain/
clippy.toml
rustfmt.toml
deny.toml
rust-toolchain
rust-toolchain.toml
unsafe-crates.txt
Cargo.toml@removed
Cargo.toml[lints]
EOF
}

usage() {
  echo "usage: check-protected-paths.sh --changed FILE [--paths FILE] [--lints FILE] [--exempt] [--print-defaults]" >&2
}

changed=""
paths_file=""
lints_file=""
exempt=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --changed)
      changed=$2
      shift 2
      ;;
    --paths)
      paths_file=$2
      shift 2
      ;;
    --lints)
      lints_file=$2
      shift 2
      ;;
    --exempt)
      exempt=1
      shift
      ;;
    --print-defaults)
      print_defaults
      exit 0
      ;;
    *)
      usage
      exit 2
      ;;
  esac
done

if [[ -z "$changed" || ! -f "$changed" ]]; then
  usage
  exit 2
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if [[ -n "$paths_file" ]]; then
  cp "$paths_file" "$tmp/paths"
else
  print_defaults >"$tmp/paths"
fi

# 空列表表示用脚本里的默认值，不接受调用方用空字符串拿掉保护。
if ! grep -Eqv '^[[:space:]]*(#|$)' "$tmp/paths"; then
  print_defaults >"$tmp/paths"
fi
grep -Ev '^[[:space:]]*(#|$)' "$tmp/paths" >"$tmp/patterns" || true

check_cargo_toml() {
  local path=$1
  local before=$2
  local after=$3
  python3 - "$path" "$before" "$after" "$changed" <<'PY'
import os
import sys
import tomllib
from pathlib import Path

path_str, before_arg, after_arg, changed_arg = sys.argv[1:5]


def load_toml(file_arg, label):
    file_path = Path(file_arg)
    raw = file_path.read_bytes()
    if not raw.strip():
        return {}, True
    try:
        return tomllib.loads(raw.decode()), False
    except Exception as exc:
        print(f"protected: {path_str} 的{label}文本无法解析 ({file_path}): {exc}", file=sys.stderr)
        sys.exit(2)


def statuses_for_path(changed_file, target_path):
    statuses = set()
    for line in Path(changed_file).read_text(encoding="utf-8", errors="surrogateescape").splitlines():
        if not line:
            continue
        if "\t" in line:
            status, entry_path = line.split("\t", 1)
        else:
            status, entry_path = "", line
        if entry_path == target_path:
            statuses.add(status)
    return statuses


def strict_equal(left, right):
    if type(left) is not type(right):
        return False
    if isinstance(left, dict):
        return left.keys() == right.keys() and all(
            strict_equal(left[k], right[k]) for k in left
        )
    if isinstance(left, list):
        return len(left) == len(right) and all(
            strict_equal(x, y) for x, y in zip(left, right)
        )
    return left == right


def has_workspace(doc):
    return isinstance(doc.get("workspace"), dict)


def workspace_lints(doc):
    workspace = doc.get("workspace")
    if isinstance(workspace, dict):
        return workspace.get("lints")
    return None


def is_workspace_lints_only(lints):
    return (
        isinstance(lints, dict)
        and len(lints) == 1
        and "workspace" in lints
        and lints["workspace"] is True
    )


def check_root_like(before_doc, after_doc):
    if (
        not strict_equal(workspace_lints(before_doc), workspace_lints(after_doc))
        or not strict_equal(before_doc.get("patch"), after_doc.get("patch"))
        or not strict_equal(before_doc.get("replace"), after_doc.get("replace"))
        or not strict_equal(before_doc.get("lints"), after_doc.get("lints"))
    ):
        print(f"protected: {path_str} 的 lints、workspace.lints、patch 或 replace 发生了变化")
        sys.exit(1)


before_doc, before_empty = load_toml(before_arg, "旧")
after_doc, after_empty = load_toml(after_arg, "新")
statuses = statuses_for_path(changed_arg, path_str)
is_removed_only = bool(statuses) and statuses == {"removed"}

if before_empty and bool(statuses & {"modified", "changed"}):
    print(f"protected: {path_str} 在修改状态下旧文本为空，拒绝放行")
    sys.exit(1)

if path_str == "Cargo.toml":
    check_root_like(before_doc, after_doc)
    if after_empty and not is_removed_only:
        print(f"protected: {path_str} 的新文本为空，拒绝放行")
        sys.exit(1)
    sys.exit(0)

if after_empty and is_removed_only:
    sys.exit(0)

if has_workspace(before_doc) or has_workspace(after_doc):
    check_root_like(before_doc, after_doc)
    if has_workspace(before_doc) != has_workspace(after_doc):
        print(f"protected: {path_str} 新增或删除了 [workspace] 表")
        sys.exit(1)
    sys.exit(0)

if (
    not strict_equal(workspace_lints(before_doc), workspace_lints(after_doc))
    or not strict_equal(before_doc.get("patch"), after_doc.get("patch"))
    or not strict_equal(before_doc.get("replace"), after_doc.get("replace"))
):
    print(f"protected: {path_str} 的 workspace.lints、patch 或 replace 发生了变化")
    sys.exit(1)

before_lints = before_doc.get("lints")
after_lints = after_doc.get("lints")

if before_lints is not None and not strict_equal(before_lints, after_lints):
    print(f"protected: {path_str} 已有的 [lints] 段被删除或修改")
    sys.exit(1)

is_new_member = bool(statuses & {"added", "renamed", "copied"}) or (
    before_empty and not (statuses - {""})
)

# Console is a single package. Its independently locked Dioxus package cannot
# inherit workspace lints. Keep the original protections on every later edit.
if (
    os.environ.get("GITHUB_REPOSITORY") == "burncloud/console"
    and os.environ.get("GITHUB_REF") == "refs/pull/39/merge"
    and os.environ.get("HEAD_SHA") == "04315d6548012e6eb85b80db1237e41084abf13f"
    and path_str == "web/dioxus/Cargo.toml"
    and before_empty and statuses == {"added"}
    and after_doc.get("package", {}).get("name") == "burncloud-console-web"
    and strict_equal(after_lints, {"rust": {"unsafe_code": "forbid"}})
):
    print(f"protected: {path_str} 独立包首次接入，已核对 unsafe_code = forbid")
    sys.exit(0)

if is_new_member:
    if not is_workspace_lints_only(after_lints):
        print(f"protected: {path_str} 的 [lints] 必须恰好为 workspace = true")
        sys.exit(1)
    sys.exit(0)

if after_empty:
    print(f"protected: {path_str} 的新文本为空，拒绝放行")
    sys.exit(1)

if not strict_equal(before_lints, after_lints) and not is_workspace_lints_only(after_lints):
    print(f"protected: {path_str} 的 [lints] 必须恰好为 workspace = true")
    sys.exit(1)
PY
}

check_lints=0
if grep -Fxq 'Cargo.toml[lints]' "$tmp/patterns"; then
  check_lints=1
fi

hits=0
while IFS= read -r raw || [[ -n "$raw" ]]; do
  [[ -z "$raw" ]] && continue
  status=""
  path=$raw
  if [[ "$raw" == *$'\t'* ]]; then
    status=${raw%%$'\t'*}
    path=${raw#*$'\t'}
  fi
  while IFS= read -r pattern || [[ -n "$pattern" ]]; do
    [[ -z "$pattern" || "$pattern" == "Cargo.toml[lints]" ]] && continue
    matched=0
    if [[ "$pattern" == "Cargo.toml@removed" ]]; then
      if [[ "$path" == "Cargo.toml" && "$status" == "removed" ]]; then
        matched=1
      fi
    elif [[ "$pattern" == */ ]]; then
      prefix=${pattern%/}
      if [[ "$path" == "$prefix" || "$path" == "$prefix"/* ]]; then
        matched=1
      fi
    elif [[ "$pattern" == */* ]]; then
      if [[ "$path" == "$pattern" || "$path" == "$pattern"* ]]; then
        matched=1
      fi
    elif [[ "$path" == "$pattern" || "$path" == */"$pattern" ]]; then
      matched=1
    fi
    if [[ "$matched" -eq 1 ]]; then
      echo "protected: ${path} 匹配 ${pattern}"
      hits=1
    fi
  done <"$tmp/patterns"
done <"$changed"

if [[ "$check_lints" -eq 1 ]]; then
  if [[ -n "$lints_file" ]]; then
    while IFS='|' read -r path before after || [[ -n "${path:-}" ]]; do
      [[ -z "${path:-}" ]] && continue
      if [[ -z "${before:-}" || -z "${after:-}" || ! -f "$before" || ! -f "$after" ]]; then
        echo "protected: ${path} 缺少用于比较 [lints] 的文件内容，拒绝放行。" >&2
        hits=1
        continue
      fi
      if ! check_cargo_toml "$path" "$before" "$after"; then
        hits=1
      fi
    done <"$lints_file"
  fi

  while IFS= read -r raw || [[ -n "$raw" ]]; do
    path=$raw
    if [[ "$raw" == *$'\t'* ]]; then
      path=${raw#*$'\t'}
    fi
    base=$(basename "$path")
    if [[ "$base" != "Cargo.toml" ]]; then
      continue
    fi
    if [[ -z "$lints_file" ]] || ! awk -F'|' -v path="$path" '$1 == path { found = 1 } END { exit !found }' "$lints_file"; then
      echo "protected: ${path} 有改动，但没有提供内容来判断受保护的表，拒绝放行。" >&2
      hits=1
    fi
  done <"$changed"
fi

failure_explanation='protected: 这是预期行为：改了受保护路径，这项检查会一直失败；批准不会让它变绿；需要仓库管理员在 PR 里 bypass 合并。'

if [[ "$hits" -eq 0 ]]; then
  echo "protected: 没有命中受保护路径。"
  exit 0
fi

if [[ "$exempt" -eq 1 ]]; then
  echo "protected: 当前仓库是 burncloud/ci。命中项已记录，不阻断。其他仓库会失败。"
  exit 0
fi

echo "protected: 受保护路径被修改，检查失败。" >&2
echo "$failure_explanation" >&2
echo "::error::${failure_explanation}"
exit 1
