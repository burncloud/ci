#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
script=$root/scripts/run-mutants.sh
workflow=$root/.github/workflows/test.yml
tmp=$(mktemp -d)
cleanup() {
  rm -rf "$tmp"
}
trap cleanup EXIT

fake_bin="$tmp/bin"
mkdir -p "$fake_bin"
cat > "$fake_bin/cargo" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$@" > "${MOCK_ARGS_FILE:?}"
if [[ -n "${DATABASE_URL+x}" ]]; then
  printf 'set:%s\n' "${DATABASE_URL}" > "${MOCK_DB_FILE:?}"
else
  printf 'unset\n' > "${MOCK_DB_FILE:?}"
fi
exit "${MOCK_EXIT_CODE:-0}"
EOF
chmod +x "$fake_bin/cargo"

repo="$tmp/repo"
mkdir -p "$repo/src"
cat > "$repo/Cargo.toml" <<'EOF'
[package]
name = "mutants-sample"
version = "0.1.0"
edition = "2021"
EOF
printf 'pub fn f() -> i32 { 1 }\n' > "$repo/src/lib.rs"
git -C "$repo" init -q
git -C "$repo" -c user.name=test -c user.email=test@example.com add .
git -C "$repo" -c user.name=test -c user.email=test@example.com commit -q -m init
base_sha=$(git -C "$repo" rev-parse HEAD)
printf 'pub fn f() -> i32 { 2 }\n' > "$repo/src/lib.rs"

runner_temp="$tmp/runner-temp"
mkdir -p "$runner_temp"
args_file="$tmp/args.txt"
db_file="$tmp/db.txt"

expect_lines() {
  local label=$1
  local file=$2
  shift 2
  local expected
  expected=$(printf '%s\n' "$@")
  local actual
  actual=$(cat "$file")
  if [[ "$actual" != "$expected" ]]; then
    echo "FAIL ${label}: 参数不匹配" >&2
    echo "--- expected ---" >&2
    printf '%s\n' "$expected" >&2
    echo "--- actual ---" >&2
    printf '%s\n' "$actual" >&2
    exit 1
  fi
}

expect_fail() {
  local label=$1
  local want_code=$2
  shift 2
  local status=0
  "$@" >/dev/null 2>&1 || status=$?
  if [[ "$status" -ne "$want_code" ]]; then
    echo "FAIL ${label}: 预期退出码 ${want_code}，实际 ${status}" >&2
    exit 1
  fi
  echo "PASS ${label}"
}

PATH="${fake_bin}:${PATH}" \
  MOCK_ARGS_FILE="$args_file" \
  MOCK_DB_FILE="$db_file" \
  EVENT_NAME=pull_request \
  BASE_SHA="$base_sha" \
  POSTGRES=false \
  DATABASE_URL='postgres://unused@127.0.0.1:5432/postgres' \
  SHARD=0 \
  SHARD_COUNT=1 \
  RUNNER_TEMP="$runner_temp" \
  bash "$script" "$repo"

expect_lines pr-in-diff "$args_file" \
  mutants --timeout 120 --sharding round-robin --shard 0/1 --in-diff "${runner_temp}/pr-shard-0.diff"
if [[ "$(cat "$db_file")" != "unset" ]]; then
  echo "FAIL pr-in-diff: POSTGRES=false 时应取消 DATABASE_URL" >&2
  exit 1
fi
if ! grep -Fq 'src/lib.rs' "${runner_temp}/pr-shard-0.diff"; then
  echo "FAIL pr-in-diff: diff 应包含改动文件 src/lib.rs" >&2
  exit 1
fi
echo "PASS pr-in-diff"

for s in 0 1 2 3; do
  PATH="${fake_bin}:${PATH}" \
    MOCK_ARGS_FILE="$args_file" \
    MOCK_DB_FILE="$db_file" \
    EVENT_NAME=push \
    BASE_SHA="" \
    POSTGRES=true \
    DATABASE_URL='postgres://postgres:postgres@127.0.0.1:5432/postgres' \
    SHARD="$s" \
    SHARD_COUNT=4 \
    RUNNER_TEMP="$runner_temp" \
    bash "$script" "$repo"

  expect_lines "push-shard-${s}" "$args_file" \
    mutants --timeout 120 --sharding round-robin --shard "${s}/4"
  if [[ "$(cat "$db_file")" != "set:postgres://postgres:postgres@127.0.0.1:5432/postgres" ]]; then
    echo "FAIL push-shard-${s}: POSTGRES=true 时应保留 DATABASE_URL" >&2
    exit 1
  fi
  echo "PASS push-shard-${s}"
done

router=(env PATH="${fake_bin}:${PATH}" MOCK_ARGS_FILE="$args_file" MOCK_DB_FILE="$db_file"
  GITHUB_REPOSITORY=burncloud/router POSTGRES=true RUNNER_TEMP="$runner_temp")
for event in pull_request merge_group; do
  "${router[@]}" EVENT_NAME="$event" BASE_SHA="$base_sha" SHARD=0 SHARD_COUNT=1 bash "$script" "$repo"
  expect_lines "router-${event}" "$args_file" \
    mutants --timeout 120 --sharding round-robin --shard 0/1 --in-diff "${runner_temp}/pr-shard-0.diff"
  expect_fail "router-${event}-null-base" 1 "${router[@]}" EVENT_NAME="$event" \
    BASE_SHA=null SHARD=0 SHARD_COUNT=1 bash "$script" "$repo"
  expect_fail "router-${event}-full" 1 "${router[@]}" EVENT_NAME="$event" \
    BASE_SHA="$base_sha" SHARD=0 SHARD_COUNT=32 bash "$script" "$repo"
done

expect_fail router-push 1 "${router[@]}" EVENT_NAME=push SHARD=0 SHARD_COUNT=32 bash "$script" "$repo"
for event in schedule workflow_dispatch; do
  expect_fail "router-${event}-partial" 1 "${router[@]}" EVENT_NAME="$event" \
    SHARD=0 SHARD_COUNT=1 bash "$script" "$repo"
  for s in {0..31}; do
    "${router[@]}" EVENT_NAME="$event" BASE_SHA="" SHARD="$s" SHARD_COUNT=32 bash "$script" "$repo"
    expect_lines "router-${event}-shard-${s}" "$args_file" \
      mutants --timeout 120 --sharding round-robin --shard "${s}/32" --caught --unviable
  done
done
echo "PASS router-shards"

PATH="${fake_bin}:${PATH}" \
  MOCK_ARGS_FILE="$args_file" \
  MOCK_DB_FILE="$db_file" \
  EVENT_NAME=pull_request \
  BASE_SHA=null \
  POSTGRES=false \
  SHARD=0 \
  SHARD_COUNT=1 \
  RUNNER_TEMP="$runner_temp" \
  bash "$script" "$repo"

expect_lines pr-null-base "$args_file" \
  mutants --timeout 120 --sharding round-robin --shard 0/1
echo "PASS pr-null-base"

expect_fail propagate-missed 2 \
  env PATH="${fake_bin}:${PATH}" MOCK_ARGS_FILE="$args_file" MOCK_DB_FILE="$db_file" MOCK_EXIT_CODE=2 \
  EVENT_NAME=push BASE_SHA="" POSTGRES=false SHARD=2 SHARD_COUNT=4 RUNNER_TEMP="$runner_temp" \
  bash "$script" "$repo"

expect_fail propagate-timeout 3 \
  env PATH="${fake_bin}:${PATH}" MOCK_ARGS_FILE="$args_file" MOCK_DB_FILE="$db_file" MOCK_EXIT_CODE=3 \
  EVENT_NAME=push BASE_SHA="" POSTGRES=false SHARD=1 SHARD_COUNT=4 RUNNER_TEMP="$runner_temp" \
  bash "$script" "$repo"

expect_fail missing-arg 2 bash "$script"
expect_fail missing-dir 1 env SHARD=0 SHARD_COUNT=1 bash "$script" "$tmp/no-such-dir"
mkdir -p "$tmp/empty-dir"
expect_fail missing-cargo-toml 1 env SHARD=0 SHARD_COUNT=1 bash "$script" "$tmp/empty-dir"
expect_fail empty-shard 1 env SHARD="" SHARD_COUNT=4 bash "$script" "$repo"
expect_fail negative-shard 1 env SHARD=-1 SHARD_COUNT=4 bash "$script" "$repo"
expect_fail leading-zero-shard 1 env SHARD=01 SHARD_COUNT=4 bash "$script" "$repo"
expect_fail empty-shard-count 1 env SHARD=0 SHARD_COUNT="" bash "$script" "$repo"
expect_fail zero-shard-count 1 env SHARD=0 SHARD_COUNT=0 bash "$script" "$repo"
expect_fail shard-out-of-range 1 env SHARD=4 SHARD_COUNT=4 bash "$script" "$repo"
expect_fail missing-runner-temp 1 \
  env PATH="${fake_bin}:${PATH}" MOCK_ARGS_FILE="$args_file" MOCK_DB_FILE="$db_file" \
  EVENT_NAME=pull_request BASE_SHA="$base_sha" POSTGRES=false SHARD=0 SHARD_COUNT=1 RUNNER_TEMP="" \
  bash "$script" "$repo"

for needle in \
  "mutants-shard:" \
  "if: &mutants-enabled" \
  "inputs.run-mutants == true &&" \
  "github.repository != 'burncloud/router' ||" \
  "github.event_name == 'pull_request' || github.event_name == 'merge_group' ||" \
  "github.event_name == 'schedule' || github.event_name == 'workflow_dispatch'" \
  "github.repository == 'burncloud/router' && github.event_name == 'merge_group' && '[0]' ||" \
  "BASE_SHA: \${{ github.event.pull_request.base.sha || github.event.merge_group.base_sha }}" \
  "RUN: *mutants-enabled" \
  "timeout-minutes: 60" \
  "fail-fast: false" \
  "github.event_name == 'pull_request' && '[0]' ||" \
  "github.repository == 'burncloud/router' && '[$(seq -s, 0 31)]' ||" \
  "'[0,1,2,3]') }}" \
  "SHARD: \${{ matrix.shard }}" \
  "SHARD_COUNT: \${{ strategy.job-total }}" \
  "bash .burncloud-ci/scripts/run-mutants.sh \"\$WORKING_DIRECTORY\"" \
  "needs: mutants-shard" \
  "if: always()" \
  "SHARD_RESULT: \${{ needs.mutants-shard.result }}"; do
  if ! grep -Fq -- "$needle" "$workflow"; then
    echo "FAIL workflow-contract: test.yml 缺少 ${needle}" >&2
    exit 1
  fi
done
echo "PASS workflow-contract"

# Exercise the actual aggregate step. Unexpected skipped, failed or cancelled shards must fail.
aggregate="$tmp/aggregate.sh"
sed -n '/^  mutants:$/,$p' "$workflow" | sed -n '/^        run: |$/,$p' | sed '1d;s/^          //' > "$aggregate"
grep -Fq SHARD_RESULT "$aggregate"
env RUN=false SHARD_RESULT=skipped bash "$aggregate"
env RUN=true SHARD_RESULT=success bash "$aggregate"
for result in failure cancelled skipped; do
  expect_fail "aggregate-${result}" 1 env RUN=true SHARD_RESULT="$result" bash "$aggregate"
done
expect_fail aggregate-unexpected-run 1 env RUN=false SHARD_RESULT=success bash "$aggregate"
