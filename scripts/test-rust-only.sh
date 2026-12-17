#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
check=$root/scripts/check-rust-only.sh

new_repo() {
  local dir
  dir=$(mktemp -d)
  git -C "$dir" init -q -b main
  printf '%s\n' "$dir"
}

track() {
  local dir=$1
  local path=$2
  local parent
  parent=$(dirname -- "$path")
  mkdir -p -- "${dir}/${parent}"
  printf 'x\n' >"${dir}/${path}"
  git -C "$dir" add -- "$path"
}

expect_ok() {
  local name=$1
  local dir=$2
  local out
  local status=0
  out=$(bash "$check" "$dir" 2>&1) || status=$?
  if [[ "$status" -ne 0 ]]; then
    echo "FAIL ${name}: 应当通过，实际 exit ${status}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -x -e 'rust-only: 已跟踪文件都在白名单内。' >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 缺少通过说明" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  echo "PASS ${name}"
}

expect_fail() {
  local name=$1
  local dir=$2
  shift 2
  local status=0
  local out
  local needle
  out=$(bash "$check" "$dir" 2>&1) || status=$?
  if [[ "$status" -eq 0 ]]; then
    echo "FAIL ${name}: 应当失败" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  for needle in "$@"; do
    if ! grep -F -x -e "rust-only: ${needle}" >/dev/null <<<"$out"; then
      echo "FAIL ${name}: 输出没有 ${needle}" >&2
      printf '%s\n' "$out" >&2
      exit 1
    fi
  done
  echo "PASS ${name}"
}

pure=$(new_repo)
track "$pure" src/lib.rs
track "$pure" crates/util/src/lib.rs
track "$pure" Cargo.toml
track "$pure" Cargo.lock
track "$pure" crates/util/Cargo.toml
track "$pure" rust-toolchain
track "$pure" rust-toolchain.toml
track "$pure" deny.toml
track "$pure" clippy.toml
track "$pure" rustfmt.toml
track "$pure" supply-chain/audits.toml
track "$pure" supply-chain/config.toml
track "$pure" supply-chain/imports.lock
track "$pure" supply-chain/nested/extra.lock
track "$pure" README.md
track "$pure" docs/guide.md
track "$pure" .github/workflows/ci.yml
track "$pure" .github/actionlint.yaml
track "$pure" .github/CODEOWNERS
track "$pure" migrations/001_init.sql
track "$pure" .gitignore
track "$pure" crates/util/.gitignore
track "$pure" Dockerfile
track "$pure" crates/svc/Dockerfile
track "$pure" .dockerignore
track "$pure" crates/svc/.dockerignore
track "$pure" compose.yaml
track "$pure" compose.yml
track "$pure" docker-compose.yml
track "$pure" docker-compose.yaml
track "$pure" .env.example
track "$pure" docker/admin.sha256.example
track "$pure" docker/sub/config.example
track "$pure" docker/init-identity.sql
track "$pure" docker/sub/init.sql
track "$pure" LICENSE
track "$pure" LICENSE-APACHE
track "$pure" LICENSE-MIT
track "$pure" LICENSE.md
track "$pure" LICENSE.txt
track "$pure" "src/my file.rs"
expect_ok pure "$pure"

migrations_only=$(new_repo)
track "$migrations_only" migrations/001_init.sql
track "$migrations_only" src/lib.rs
expect_ok migrations-sql "$migrations_only"

outside=$(new_repo)
track "$outside" src/lib.rs
track "$outside" migrations/001_init.sql
track "$outside" schema.sql
status=0
out=$(bash "$check" "$outside" 2>&1) || status=$?
if [[ "$status" -eq 0 ]]; then
  echo "FAIL sql-outside: 应当失败" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: schema.sql' >/dev/null <<<"$out"; then
  echo "FAIL sql-outside: 输出没有 schema.sql" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if grep -F -x -e 'rust-only: migrations/001_init.sql' >/dev/null <<<"$out"; then
  echo "FAIL sql-outside: migrations 内的 sql 不应报出" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
echo "PASS sql-outside"

scripts_dir=$(new_repo)
track "$scripts_dir" src/lib.rs
track "$scripts_dir" Cargo.toml
track "$scripts_dir" tools/gen.py
track "$scripts_dir" scripts/run.sh
expect_fail py-sh "$scripts_dir" tools/gen.py scripts/run.sh

lock_outside=$(new_repo)
track "$lock_outside" src/lib.rs
track "$lock_outside" Cargo.lock
track "$lock_outside" supply-chain/imports.lock
track "$lock_outside" deps.lock
expect_fail lock-outside "$lock_outside" deps.lock

github_other=$(new_repo)
track "$github_other" src/lib.rs
track "$github_other" .github/workflows/ci.yml
track "$github_other" .github/CODEOWNERS
track "$github_other" .github/notes.txt
expect_fail github-other "$github_other" .github/notes.txt

status=0
out=$(bash "$check" --exempt "$scripts_dir" 2>&1) || status=$?
if [[ "$status" -ne 0 ]]; then
  echo "FAIL exempt: 应当通过，实际 exit ${status}" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: tools/gen.py' >/dev/null <<<"$out"; then
  echo "FAIL exempt: 没有记录 tools/gen.py" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: scripts/run.sh' >/dev/null <<<"$out"; then
  echo "FAIL exempt: 没有记录 scripts/run.sh" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: 当前仓库是 burncloud/ci。不合规文件已记录，不阻断。其他仓库会失败。' >/dev/null <<<"$out"; then
  echo "FAIL exempt: 缺少豁免说明" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
echo "PASS exempt"

license_py=$(new_repo)
track "$license_py" src/lib.rs
track "$license_py" LICENSE
track "$license_py" LICENSE-MIT
track "$license_py" LICENSE-APACHE
track "$license_py" LICENSE.md
track "$license_py" LICENSE.txt
track "$license_py" LICENSE.py
status=0
out=$(bash "$check" "$license_py" 2>&1) || status=$?
if [[ "$status" -eq 0 ]]; then
  echo "FAIL license-py: 应当失败" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: LICENSE.py' >/dev/null <<<"$out"; then
  echo "FAIL license-py: 输出没有 LICENSE.py" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
for kept in LICENSE LICENSE-MIT LICENSE-APACHE LICENSE.md LICENSE.txt src/lib.rs; do
  if grep -F -x -e "rust-only: ${kept}" >/dev/null <<<"$out"; then
    echo "FAIL license-py: ${kept} 不应报出" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
done
echo "PASS license-py"

space=$(new_repo)
track "$space" "src/my file.rs"
track "$space" "bad name.py"
status=0
out=$(bash "$check" "$space" 2>&1) || status=$?
if [[ "$status" -eq 0 ]]; then
  echo "FAIL space: 应当失败" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: bad name.py' >/dev/null <<<"$out"; then
  echo "FAIL space: 输出没有 bad name.py" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if grep -F -x -e 'rust-only: src/my file.rs' >/dev/null <<<"$out"; then
  echo "FAIL space: src/my file.rs 不应报出" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
echo "PASS space"

gitlink=$(new_repo)
track "$gitlink" src/lib.rs
track "$gitlink" README.md
git -C "$gitlink" update-index --add --cacheinfo 160000,0123456789abcdef0123456789abcdef01234567,vendor.md
status=0
out=$(bash "$check" "$gitlink" 2>&1) || status=$?
if [[ "$status" -eq 0 ]]; then
  echo "FAIL gitlink: 应当失败" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: vendor.md' >/dev/null <<<"$out"; then
  echo "FAIL gitlink: 输出没有 vendor.md" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if grep -F -x -e 'rust-only: README.md' >/dev/null <<<"$out"; then
  echo "FAIL gitlink: README.md 不应报出" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if grep -F -x -e 'rust-only: src/lib.rs' >/dev/null <<<"$out"; then
  echo "FAIL gitlink: src/lib.rs 不应报出" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
echo "PASS gitlink"

symlink_rs=$(new_repo)
track "$symlink_rs" src/lib.rs
ln -s ../tools/x.py "$symlink_rs/src/evil.rs"
git -C "$symlink_rs" add -- src/evil.rs
if ! git -C "$symlink_rs" ls-files -s -- src/evil.rs | grep -q '^120000 '; then
  echo "FAIL symlink-rs: 索引不是 120000" >&2
  git -C "$symlink_rs" ls-files -s -- src/evil.rs >&2
  exit 1
fi
status=0
out=$(bash "$check" "$symlink_rs" 2>&1) || status=$?
if [[ "$status" -eq 0 ]]; then
  echo "FAIL symlink-rs: 应当失败" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: src/evil.rs' >/dev/null <<<"$out"; then
  echo "FAIL symlink-rs: 输出没有 src/evil.rs" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if grep -F -x -e 'rust-only: src/lib.rs' >/dev/null <<<"$out"; then
  echo "FAIL symlink-rs: src/lib.rs 不应报出" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
echo "PASS symlink-rs"

symlink_sql=$(new_repo)
track "$symlink_sql" src/lib.rs
track "$symlink_sql" migrations/0001.sql
ln -s /etc/passwd "$symlink_sql/migrations/0002.sql"
git -C "$symlink_sql" add -- migrations/0002.sql
if ! git -C "$symlink_sql" ls-files -s -- migrations/0002.sql | grep -q '^120000 '; then
  echo "FAIL symlink-sql: 索引不是 120000" >&2
  git -C "$symlink_sql" ls-files -s -- migrations/0002.sql >&2
  exit 1
fi
status=0
out=$(bash "$check" "$symlink_sql" 2>&1) || status=$?
if [[ "$status" -eq 0 ]]; then
  echo "FAIL symlink-sql: 应当失败" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: migrations/0002.sql' >/dev/null <<<"$out"; then
  echo "FAIL symlink-sql: 输出没有 migrations/0002.sql" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if grep -F -x -e 'rust-only: migrations/0001.sql' >/dev/null <<<"$out"; then
  echo "FAIL symlink-sql: migrations/0001.sql 不应报出" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if grep -F -x -e 'rust-only: src/lib.rs' >/dev/null <<<"$out"; then
  echo "FAIL symlink-sql: src/lib.rs 不应报出" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
echo "PASS symlink-sql"

crate_sql=$(new_repo)
track "$crate_sql" src/lib.rs
track "$crate_sql" migrations/0001.sql
track "$crate_sql" crates/x/migrations/0001.sql
expect_ok crate-migrations "$crate_sql"

expect_direct_sql_fail() {
  local name=$1
  local bad=$2
  local dir
  dir=$(new_repo)
  track "$dir" src/lib.rs
  track "$dir" migrations/0001.sql
  track "$dir" "$bad"
  local status=0
  local out
  out=$(bash "$check" "$dir" 2>&1) || status=$?
  if [[ "$status" -eq 0 ]]; then
    echo "FAIL ${name}: 应当失败" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if ! grep -F -x -e "rust-only: ${bad}" >/dev/null <<<"$out"; then
    echo "FAIL ${name}: 输出没有 ${bad}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  if grep -F -x -e 'rust-only: migrations/0001.sql' >/dev/null <<<"$out"; then
    echo "FAIL ${name}: migrations/0001.sql 不应报出" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
  echo "PASS ${name}"
}

expect_direct_sql_fail migrations-subdir migrations/sub/0001.sql
expect_direct_sql_fail crate-migrations-subdir crates/x/migrations/sub/0001.sql
expect_direct_sql_fail sql-beside-crate crates/x/0001.sql
expect_direct_sql_fail migrations-name-prefix my-migrations/0001.sql
expect_direct_sql_fail migrations-name-suffix migrations-old/0001.sql

mig_script=$(new_repo)
track "$mig_script" src/lib.rs
track "$mig_script" migrations/0001.sql
track "$mig_script" migrations/tool.py
track "$mig_script" migrations/run.sh
status=0
out=$(bash "$check" "$mig_script" 2>&1) || status=$?
if [[ "$status" -eq 0 ]]; then
  echo "FAIL migrations-script: 应当失败" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: migrations/tool.py' >/dev/null <<<"$out"; then
  echo "FAIL migrations-script: 输出没有 migrations/tool.py" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if ! grep -F -x -e 'rust-only: migrations/run.sh' >/dev/null <<<"$out"; then
  echo "FAIL migrations-script: 输出没有 migrations/run.sh" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
if grep -F -x -e 'rust-only: migrations/0001.sql' >/dev/null <<<"$out"; then
  echo "FAIL migrations-script: migrations/0001.sql 不应报出" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
echo "PASS migrations-script"

docker_variants=$(new_repo)
track "$docker_variants" src/lib.rs
track "$docker_variants" Dockerfile
track "$docker_variants" .dockerignore
track "$docker_variants" crates/svc/Dockerfile
track "$docker_variants" crates/svc/.dockerignore
track "$docker_variants" dockerfile
track "$docker_variants" Dockerfile.bak
track "$docker_variants" .dockerignore.save
status=0
out=$(bash "$check" "$docker_variants" 2>&1) || status=$?
if [[ "$status" -eq 0 ]]; then
  echo "FAIL docker-variants: 应当失败" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
for bad in dockerfile Dockerfile.bak .dockerignore.save; do
  if ! grep -F -x -e "rust-only: ${bad}" >/dev/null <<<"$out"; then
    echo "FAIL docker-variants: 输出没有 ${bad}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
done
for kept in src/lib.rs Dockerfile .dockerignore crates/svc/Dockerfile crates/svc/.dockerignore; do
  if grep -F -x -e "rust-only: ${kept}" >/dev/null <<<"$out"; then
    echo "FAIL docker-variants: ${kept} 不应报出" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
done
echo "PASS docker-variants"

deploy_ok=$(new_repo)
track "$deploy_ok" src/lib.rs
track "$deploy_ok" Dockerfile
track "$deploy_ok" .dockerignore
track "$deploy_ok" compose.yaml
track "$deploy_ok" compose.yml
track "$deploy_ok" docker-compose.yml
track "$deploy_ok" docker-compose.yaml
track "$deploy_ok" .env.example
track "$deploy_ok" docker/admin.sha256.example
track "$deploy_ok" docker/sub/config.example
track "$deploy_ok" docker/config.example.toml
track "$deploy_ok" docker/init-identity.sql
track "$deploy_ok" docker/sub/init.sql
track "$deploy_ok" migrations/001_init.sql
expect_ok deploy-files "$deploy_ok"

deploy_outside=$(new_repo)
track "$deploy_outside" src/lib.rs
track "$deploy_outside" compose.yaml
track "$deploy_outside" compose.yml
track "$deploy_outside" docker-compose.yml
track "$deploy_outside" docker-compose.yaml
track "$deploy_outside" .env.example
track "$deploy_outside" docker/admin.sha256.example
track "$deploy_outside" docker/init-identity.sql
track "$deploy_outside" sub/compose.yaml
track "$deploy_outside" docker/compose.yaml
track "$deploy_outside" crates/svc/docker-compose.yml
track "$deploy_outside" config.yaml
track "$deploy_outside" deploy/app.yml
track "$deploy_outside" compose.override.yaml
track "$deploy_outside" docker/values.yaml
track "$deploy_outside" .env
track "$deploy_outside" .env.local
track "$deploy_outside" sub/.env.example
track "$deploy_outside" docker/.env
track "$deploy_outside" foo.example
track "$deploy_outside" config/app.example
track "$deploy_outside" docker/admin.sha256
track "$deploy_outside" docker/init.sh
track "$deploy_outside" crates/svc/docker/admin.sha256.example
track "$deploy_outside" scripts/init.sql
track "$deploy_outside" docker-extra/init.sql
track "$deploy_outside" crates/svc/docker/init.sql
track "$deploy_outside" COMPOSE.YAML
track "$deploy_outside" docker/init.SQL
track "$deploy_outside" docker/admin.sha256.example.bak
track "$deploy_outside" Makefile
status=0
out=$(bash "$check" "$deploy_outside" 2>&1) || status=$?
if [[ "$status" -eq 0 ]]; then
  echo "FAIL deploy-outside: 应当失败" >&2
  printf '%s\n' "$out" >&2
  exit 1
fi
for bad in \
  sub/compose.yaml \
  docker/compose.yaml \
  crates/svc/docker-compose.yml \
  config.yaml \
  deploy/app.yml \
  compose.override.yaml \
  docker/values.yaml \
  .env \
  .env.local \
  sub/.env.example \
  docker/.env \
  foo.example \
  config/app.example \
  docker/admin.sha256 \
  docker/init.sh \
  crates/svc/docker/admin.sha256.example \
  scripts/init.sql \
  docker-extra/init.sql \
  crates/svc/docker/init.sql \
  COMPOSE.YAML \
  docker/init.SQL \
  docker/admin.sha256.example.bak \
  Makefile; do
  if ! grep -F -x -e "rust-only: ${bad}" >/dev/null <<<"$out"; then
    echo "FAIL deploy-outside: 输出没有 ${bad}" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
done
for kept in \
  src/lib.rs \
  compose.yaml \
  compose.yml \
  docker-compose.yml \
  docker-compose.yaml \
  .env.example \
  docker/admin.sha256.example \
  docker/init-identity.sql; do
  if grep -F -x -e "rust-only: ${kept}" >/dev/null <<<"$out"; then
    echo "FAIL deploy-outside: ${kept} 不应报出" >&2
    printf '%s\n' "$out" >&2
    exit 1
  fi
done
echo "PASS deploy-outside"

# Use a separate copy of the workflow policy for a tiny, reproducible asset.
(
  snapshot=$(new_repo)
  trusted=$(mktemp -d)
  trap 'rm -rf "$snapshot" "$trusted"' EXIT
  cp "$check" "$trusted/"
  check="$trusted/check-rust-only.sh"
  asset=web/dioxus/locales/en.json
  track "$snapshot" "$asset"
  git -C "$snapshot" ls-files -s >"$trusted/console-web-assets.txt"
  export GITHUB_REPOSITORY=burncloud/console
  expect_ok console-approved "$snapshot"
  GITHUB_REPOSITORY=other/console expect_fail console-fork "$snapshot" "$asset"
  GITHUB_REPOSITORY=burncloud/next expect_fail console-other-repo "$snapshot" "$asset"
  git -C "$snapshot" update-index --chmod=+x "$asset"
  expect_fail console-mode "$snapshot" "$asset"
  git -C "$snapshot" update-index --chmod=-x "$asset"
  track "$snapshot" web/dioxus/locales/unlisted.json
  expect_fail console-unknown "$snapshot" web/dioxus/locales/unlisted.json
  printf 'changed\n' >>"$snapshot/$asset"
  git -C "$snapshot" add -- "$asset"
  expect_fail console-modified "$snapshot" "$asset"
)
if [[ $(wc -l <"$root/scripts/console-web-assets.txt") -ne 48 ]] ||
   grep -Ev $'^100644 [0-9a-f]{40} 0\tweb/dioxus/[a-zA-Z0-9_./-]+$' "$root/scripts/console-web-assets.txt"; then
  echo 'FAIL: malformed review list for console/web' >&2
  exit 1
fi
