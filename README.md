# burncloud/ci

BurnCloud 各 Rust crate 仓库共用的 GitHub Actions。规则只改这里。现在走 GitHub 免费套餐：清单仓库保持公开，调用方 `uses` 用 `@latest`，再配单仓库规则集和 CODEOWNERS。要钉死某一次发布就用 40 位 SHA 或 `vX.Y.Z`。禁止 `v1` 这类别的浮动标签，也禁止分支名。组织级 required workflow 需要 Team，写在 [docs/org-ruleset.md](docs/org-ruleset.md)，升级之后再用。调用方仓库里的 YAML 挡不住改检查：PR 可以改 `protected-paths`、换掉 `uses`，或写同名空 job。改工作流靠 CODEOWNERS 审批。`rustburn` 负责写代码，是 owner，紧急时走仓库管理员的 pull request bypass。`ivories`（GitHub id `12606587`）负责审批，是 Code Owner。

调用方放这一份。工作流不要命名为 `Rust`，否则并发组会撞名。模板用 `name: CI`：

```yaml
name: CI
on:
  pull_request:
    types: [opened, synchronize, reopened, edited]
  merge_group:
  push:
    branches: [main]
permissions:
  contents: read
  pull-requests: read
concurrency:
  group: ci-${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
jobs:
  rust:
    uses: burncloud/ci/.github/workflows/rust.yml@latest
    with:
      run-proptest: false
      run-fuzz: false
      run-mutants: false
```

`pull_request` 写上 `edited` 后，只改正文也会重新跑。不写 `types` 时默认没有 `edited`。`pull-requests: read` 给 `pr-body` 用：检查在运行时读取当前正文，编辑后重跑能看到新内容。

升级到 Team 并启用组织级 required workflow 之后，再删掉这份 `uses` job，否则会和注入的 `rust.yml` 各跑一遍。免费套餐下留着这个 job，它就是清单仓库的 CI。

仓库设置里两处要改：

- Actions → General → Fork pull request workflows：选 Require approval for all outside collaborators。外部贡献者的 PR 在批准之前不跑 Actions。
- Actions → General → Workflow permissions：关闭 Allow GitHub Actions to create and approve pull requests。

插件仓库要额外检查 wasm 目标时再传 `targets`。这一项不放进上面的通用模板。只检查库和二进制，不编译测试：

```yaml
jobs:
  rust:
    uses: burncloud/ci/.github/workflows/rust.yml@latest
    with:
      targets: wasm32-wasip2
```

仓库根要提交 `rust-toolchain.toml`，不要依赖浮动的 `stable`。工作流先读这个文件（仓库根优先，其次是 `working-directory`），没有才用 `toolchain` 输入。文件本身在默认受保护路径里。

`working-directory` 默认是仓库根。一个仓库里有多个 crate 时，不要共用一个叫 `rust` 的 job，见 [docs/org-ruleset.md](docs/org-ruleset.md)。并发组是 `rust-${{ github.workflow }}-${{ PR 号或 ref }}-${{ inputs.concurrency-key }}`。直接触发时工作流名是 `Rust`；`uses` 调用时是调用方工作流的名字。调用方的工作流不要命名为 `Rust`，否则和直接触发或 required workflow 注入的组名相同，两边会互相取消。同一次工作流里如果调用两次，看到的工作流名相同，每次要传不同的 `concurrency-key`，否则后一次会取消整次运行。直接由 `pull_request` 触发时 key 留空，同一 PR 的新提交仍会取消旧运行。

## 版本怎么固定

调用方 `uses` 用 `@latest`。也可以钉 40 位完整 SHA，或不可移动的 `vX.Y.Z`。禁止 `v1` 这类别的浮动标签，也禁止分支名。`latest` 只接受这一个小写名字。SHA 接受大小写十六进制，`v` 只小写。检查在 [`scripts/check-pinned-ref.sh`](scripts/check-pinned-ref.sh)。

合并到 `main` 且该提交的 CI 全绿后，由仓库管理员或 Cursor GitHub App 把 `latest` 移到该提交，不再打新的 `vX.Y.Z`。已有的历史 `vX.Y.Z` 标签仍保持不可改、不可删。调用方跟着 `latest` 前进；要钉死某一次提交就改用 40 位提交 SHA。

Cursor GitHub App（app id `1210556`，slug `cursor`，来自 `GET /apps/cursor`）可以创建 `v*`，也可以创建并移动 `latest`。它不能修改或删除已有的 `v*`，也不能删除 `latest`。仓库管理员同样只能创建 `v*` 和移动 `latest`。

规则集变更先保持仓库里的期望 JSON 为 `disabled`。导入或更新线上规则后，先按 `disabled` 读回比对，再把线上改成 `active` 并再比对一次。不要把 `active` 写回仓库。

| 引用 | 结果 |
| --- | --- |
| `@latest` | 指向当前发布。合并到 main 且 CI 全绿后移到该提交。 |
| `@<40 位 SHA>` | 固定在那一次提交。 |
| `@vX.Y.Z` | 固定在这个三位版本标签上。标签不要移动，也不要删除。 |
| `@v1`、`@Latest`、分支名 | 禁止。 |

本仓库的 action 都钉完整提交 SHA，注释里写发行标签。`dtolnay/rust-toolchain` 的 `v1` 会移动，所以钉 2026-11-15 的 `df2a88e9fe4098bad09cb42c3dec7187f15861fc`。`Swatinem/rust-cache` 钉 `d1527c8f67ef9af357290475d4af4b0fab8f12e0`（v2.9.3），并且只在 `refs/heads/main` 上 `save-if`。cargo 子命令用 `taiki-e/install-action` v2.90.8（`fe3acb53a98b62c772db35de75ce0e4595e7ca8c`），写上工具版本。清单里有的工具设 `fallback: none`。cargo-fuzz 不在这份清单里，用同一 action 的 `cargo-binstall` 回退安装预编译的 `cargo-fuzz@0.13.2`，不再 `cargo install` 从源码编译。

当前工具版本：cargo-deny 0.22.0、cargo-audit 0.23.0、cargo-vet 0.10.3、cargo-semver-checks 0.51.0、cargo-mutants 27.1.0、wasm-tools 1.263.0、cargo-fuzz 0.13.2。

脚本和默认 `deny.toml` 用 `actions/checkout` 取工作流定义仓库的 `job.workflow_sha`，放到 `.burncloud-ci`，不再从 `raw.githubusercontent.com` 下载。

可复用工作流里再调用本仓库的工作流，统一写成 `burncloud/ci/.github/workflows/<file>.yml@latest`。`./` 和 `$/` 在别的仓库 push 到 main 时都按调用方仓库解析，解析阶段就失败。v1.2.2 的 `$/` 已经在 billing 的 push 上这样失败过。

[`scripts/check-reusable-uses.sh`](scripts/check-reusable-uses.sh) 校验可复用工作流里的 `uses`：禁止 `./` 和 `$/`，调用本仓库工作流必须写 `@latest`（不再用 40 位 sha），调用第三方 action 必须钉 40 位小写 sha。

因为 `rust.yml` 的嵌套引用指向 `@latest`，本仓库 PR 上 `rust.yml` 里的嵌套 job 会拉到旧的 `latest`；因此 `.github/workflows/ci.yml` 用相对路径 `./` 直接调用 `lint.yml`（`lint-self`）、`test.yml`（`postgres`）、`supply-chain.yml`（`supply-chain-self`）、`api.yml`（`api-self`）和 `protect.yml`（`protect-self`），在 PR 上直接验证本分支的嵌套工作流与脚本改动。

改 `lint.yml`、`test.yml`、`supply-chain.yml`、`api.yml`、`protect.yml` 以及 `scripts/`、`deny.toml` 时不再需要两步 PR，也不再需要 `release-ready` 检查。单 PR 合并到 `main` 且该提交的 CI 全绿后，由仓库管理员或 Cursor GitHub App 把 `latest` 标签移到该提交即完成发版。

## 接口兼容

[`scripts/check-workflow-interface.sh`](scripts/check-workflow-interface.sh) 比较可复用工作流的 `on.workflow_call`：输入、是否必填、默认值、输出、secret，以及 job 实际需要的 `permissions`。job 写了 `permissions` 就用 job 的，否则用工作流顶层的；调用方要授予的是这些权限的并集。pull request 上比较 base 与 head，否则比较最新 `vX.Y.Z` 与 `HEAD`。

破坏性变更：删除或重命名输入、输出、secret；输入或 secret 变为必填；新增必填输入或 secret；默认值变化。没写默认值时 string 是空串、boolean 是 false、number 是 0，写成同样的值不算变。调用方需要新权限，或把 `read` 升到 `write`，也算破坏。新增可选输入、输出、secret 不算。

仓库根 [`VERSION`](VERSION) 是 `MAJOR.MINOR.PATCH`，不加 `v`。发版标签必须是 `v` 加这一行。只有 head 的主版本号高于 base，才放行破坏性变更。base 没有 `VERSION` 时，用该提交上的 `vX.Y.Z` 标签。`v1.3.5` 要求调用方加上 `pull-requests: read`，仍按次版本发布，就是这里要拦住的事。

## 六层

汇总工作流是 [`.github/workflows/rust.yml`](.github/workflows/rust.yml)。它有 `workflow_call`、`pull_request` 和 `merge_group`。权限是 `contents: read` 与 `pull-requests: read`。`cargo` 命令带 `--locked`。同一 PR 的新提交会取消旧运行。

直接被 `pull_request` 触发、且仓库根没有 `Cargo.toml` 时，会改用 `tests/fixture`。这只为了本仓库自测。crate 仓库应把清单放在根目录，或通过 `working-directory` 指进去。

### 1. 格式与静态检查 `lint.yml`

| job | 做什么 |
| --- | --- |
| `fmt` | `cargo fmt --all --check` |
| `clippy` | 按 `cargo metadata` 把库目标（`--lib`）、其余非测试目标和 `--tests` 分开跑 `cargo clippy --locked --workspace --all-features`。两边都是 `-D warnings -W clippy::pedantic`。非测试额外拒绝 `unwrap`、`expect`、`panic!`、`todo!`、`unimplemented!`、通配枚举臂，以及没有 `reason` 的 `#[allow]`；库目标额外开启 `-D missing_docs`。见下文。 |
| `exhaustive` | 只对基线中不存在的新增库包跑 clippy，拒绝未标 `#[non_exhaustive]` 的公开 enum 和 struct。见下文。 |
| `comments` | 扫描调用方仓库全部 `*.rs`，拒绝叙述性注释和 `#[rustfmt::skip]`。见下文。 |
| `unsafe` | 读每个 crate 的 `Cargo.toml`。必须有 `[lints.rust] unsafe_code = "forbid"`（或继承 workspace 的同名设置），由编译器在 `cargo clippy` / `cargo test` 时强制。需要 unsafe 的包把包名写进受保护的 `unsafe-crates.txt`。不再扫描源码文本。 |

#### 错误变 lint

审查里被拒绝、反复出现的问题，就把它变成一条 lint 或检查，而不是靠人记住。上面的 clippy 分组和 `comments` 就是按这个原则收进来的。

`lint / clippy` 对库目标（`--lib`）开启 `-D missing_docs`，覆盖公开项、公开结构体字段、公开枚举变体及结构变体字段；二进制、example、bench 与测试 target 不受 `missing_docs` 影响。目标只选 `cargo metadata` 里真实存在的 kind：工作区里没有任何库时不能加 `--lib`，否则 cargo 会直接失败。没有的二进制、example、bench 同样不加。

库目标（有库时单独跑 `--lib`）与其余非测试目标（有二进制加 `--bins`，有 example 加 `--examples`，每个 `[[bench]]` 加 `--bench <name>`，不用 `--benches`，避免把 `#[cfg(test)]` 编进非测试检查）在原有 `-D warnings -W clippy::pedantic` 之上拒绝 `clippy::unwrap_used`、`clippy::expect_used`、`clippy::panic`、`clippy::todo`、`clippy::unimplemented`、`clippy::wildcard_enum_match_arm`、`clippy::allow_attributes_without_reason`，以及 `unused_must_use`、`dead_code`；其中 `--lib` 额外拒绝 `missing_docs`。

测试那一次只在存在 `test = true` 的目标或 `tests/` 集成测试时跑 `--tests`。上面七个 clippy 限制类 lint 用 `-A` 放行，所以测试里可以写 `unwrap`、`expect`、`panic!`、`todo!`、`unimplemented!`、通配枚举臂，以及不写 `reason` 的 `#[allow]`。`unused_must_use` 和 `dead_code` 仍然拒绝。`-D warnings -W clippy::pedantic` 保持不变。

`build.rs` 跟着触发它的那次编译使用同一组 flag。普通 crate 会先做非测试编译，因此构建脚本走严格那一组。

`lint / exhaustive` 跑 [`scripts/run-exhaustive-lints.sh`](scripts/run-exhaustive-lints.sh)，基线选择与 `semver` 相同：pull request 上用 base sha，否则用最新 tag；没有 base 也没有 tag 时跳过。它用基线 worktree 和当前的 `cargo metadata` 求库包差集，只对「基线中不存在的新增库包」跑 `cargo clippy --package <name> --lib --all-features -- -F clippy::exhaustive_enums -F clippy::exhaustive_structs`。已有带基线的库包完全不启用这两个 lint，现有 crate 不会因为旧的公开类型未标 `#[non_exhaustive]` 而失败。只检查库包，纯二进制不检查；没有新增库包时退出 0 并说明。基线提交上不存在 `Cargo.toml` 时没有可比对的基线，把当前全部库包都视为新增库包逐个检查并说明；没有库包时退出 0。这个 job 是新加的。调用方把钉住的 workflow sha 更新到包含它的版本后才会跑到它，检查名是 `<工作流名> / lint / exhaustive`（`rust.yml` 调用时为 `rust / lint / exhaustive`）。把它写进 `docs/rulesets` 的必需检查是另一项改动，本 PR 不做。

`lint / comments` 跑 [`scripts/check-comments.py`](scripts/check-comments.py)，扫调用方仓库全部 `*.rs`。`target/`、`vendor/`、`.burncloud-ci/`、`mutants.out` 只在仓库根跳过，嵌套的同名目录仍会扫描。只允许这四类：

- 文件最前面的许可证行：`// SPDX-License-Identifier: ...` 和 `// Copyright ...`。
- 紧挨真正公开 API 的 `///`，以及等价的 `#[doc = "..."]` 和 `#[cfg_attr(..., doc = "...")]`。中间只能是属性或其他文档，不能空一行。`pub(crate)`、`pub(super)`、`pub(in ...)` 不算公开 API。私有 `mod` 里的 `pub` 项默认不算，但被同 crate 的 `pub use` 重新导出的私有模块公开项允许紧挨文档。`pub enum` 的直接变体及其结构变体字段、`pub trait` 的直接成员 `fn`、`type`、`const`（`fn` 前面可以有 `unsafe` 和 `async`）按语法不能写 `pub`（rustc E0449），这些成员允许紧挨的文档；`macro_rules!` 展开体里公开枚举的重复 `$(...)*` / `$(...)+` 中生成的变体及其后紧接的显式变体，也允许紧挨文档。私有 enum、`pub(crate)` enum、私有结构体字段、私有 trait、`pub(crate)` trait、impl 块里的方法，以及表达式块/函数体里的文档，仍然拒绝。
- 文件或 `mod` 正文开头、任何条目前的 `//!`，以及等价的 `#![doc = "..."]`。`#![...]` 可以写在这些文档前面。
- 外部约束。注释文本固定为 `// EXTERNAL: https://...`，可以单独成行，也可以写在代码行末尾。`https://` 后面不能有空格。

其余 `//` 和 `/* */`（包括 `/** */`）都报 `文件:行号`。字符串、原始字符串、字节串、c 字符串和字符字面量里的 `//` 会跳过。

`lint / comments` 还跑 [`scripts/check-rustfmt-skip.py`](scripts/check-rustfmt-skip.py)，扫同一批 `*.rs`，拒绝外属性 `#[rustfmt::skip]` 和内属性 `#![rustfmt::skip]`，允许 `#[ rustfmt :: skip ]` 这类空白差异，也抓 `#[cfg_attr(..., rustfmt::skip)]`（含嵌套 `cfg_attr`）和 `#[cfg_attr(rustfmt, rustfmt_skip)]` 这类旧式单标识符（单独的 `#[rustfmt_skip]` 不拦），以及 `r#rustfmt`、`r#skip` 这类原始标识符写法。它复用 `check-comments.py` 的 Rust 分词器和文件遍历，只检查真正的属性，字符串、原始字符串、字符字面量和注释里的同样文字不会误报。共享分词器不产出 `:`，所以属性路径里的 `::` 由本脚本按源文本自行识别；判定要求路径是 `rustfmt :: skip`，中间可以隔空白或注释，`#[rustfmt skip]`、`#[doc = stringify!(rustfmt::skip)]` 这类同名词不会命中。

### 2. 测试 `test.yml`

| job | 做什么 |
| --- | --- |
| `cargo-test` | `cargo test --locked --workspace --all-targets --all-features`。`postgres` 默认 false。 |
| `doc-test` | `cargo test --locked --workspace --doc` |
| `cargo-doc` | `RUSTDOCFLAGS=-D warnings cargo doc --locked --workspace --no-deps --all-features` |
| `msrv` | 按每个 crate 的 `rust-version` 跑 `cargo check --locked`。都没写就跳过并说明。 |
| `extra-targets` | `targets` 输入为空则跳过。插件仓库可传 `wasm32-wasip2`。只检查库和二进制，不编译测试。这一项不会变成第 9 节的非 Unix 检查，也不读取那个默认目标。 |
| `wit` | 没有 `wit/`（或 `wit-dir`）就跳过。有目录则对整个目录跑一次 `wasm-tools component wit`。若有基线提交，再用 `git diff` 报告接口差异；没有成熟的 WIT 兼容性工具，差异不因此失败。 |
| `proptest` | 默认关。打开后没有 `proptest` 依赖则失败；有则 `PROPTEST_CASES=256`。 |
| `fuzz` | 默认关。打开后没有 `fuzz/Cargo.toml` 或 target 则失败。有则用 `nightly-2026-11-20` 构建并每个目标最多跑 15 秒。`cargo-fuzz` 0.13.2 的 build 子命令没有 `--locked`，所以先 `cargo metadata --locked`。Linux 预编译包是 musl，构建时显式指定 `x86_64-unknown-linux-gnu`，否则会去编 musl 目标。 |
| `mutants` | 默认关。开启后由 `mutants-shard` 执行 [`scripts/run-mutants.sh`](scripts/run-mutants.sh)（单分片超时 60 分钟、`fail-fast: false`），再由汇总作业 `mutants` 校验全部分片成功（任一分片失败或超时取消均失败，保持检查名不变）。pull request 上用 `git diff --relative` 加 `--in-diff`（1 分片 `0/1`）；非 pull request（如 `main` push、`merge_group`）按 `--sharding round-robin` 跑完整突变集合。默认 4 分片，`burncloud/router` 用 32 分片，逐项记录检出和无法编译的突变。分片总数取自矩阵的 `strategy.job-total`。每个突变测试限时 120 秒，漏检或超时均失败。`postgres` 为 true 时和 `cargo-test` 挂同一套 Postgres，并设置同一个 `DATABASE_URL`。 |

`postgres` 是 `rust.yml` 和 `test.yml` 的 `workflow_call` 布尔输入，默认 false。调用方这样打开：

```yaml
jobs:
  rust:
    uses: burncloud/ci/.github/workflows/rust.yml@latest
    with:
      postgres: true
```

`test.yml` 的 `cargo-test` 和 `mutants-shard` 在 `postgres` 为 true 时都挂 Postgres 16。镜像按 digest 钉成 `postgres@sha256:07abc3f43c9395b0bdbbab36bc25ddb0e8d83cd4fcafb5fb7d6abe14ff156dd8`，健康检查命令是 `pg_isready`。这两个 job 里的 `DATABASE_URL` 是 `postgres://postgres:postgres@127.0.0.1:5432/postgres`。为 false 时 `image` 是空字符串，服务不启动，也不设置 `DATABASE_URL`。对外必需检查名仍是 `cargo-test` 和 `mutants`（`mutants` 汇总 `mutants-shard` 的全部结果）。`services` 不能写 `if`，条件只能放在 `image` 表达式里。

`rust.yml` 的 `test` job 把 `postgres` 转给 `test.yml`。默认 false 时不挂服务，也不设置 `DATABASE_URL`，跑的 job 和以前一样。本仓库的 `ci.yml` 另用 `./.github/workflows/test.yml` 直接调用，并传 `postgres: true`。

### 3. 供应链 `supply-chain.yml`

| job | 做什么 |
| --- | --- |
| `deny` | 从 `working-directory` 向上找调用方的 `deny.toml`。没有则用本仓库 checkout 里的默认文件。 |
| `audit` | `cargo audit`。没有 `Cargo.lock` 就失败。 |
| `vet` | 见下文。 |

默认 [`deny.toml`](deny.toml) 只允许 crates.io，另外用 `[sources.allow-org] github = ["burncloud"]` 允许本组织的 git 依赖。`required-git-spec = "tag"` 表示 git 依赖至少要写 tag；rev 比 tag 更具体，同样允许。只写 branch，或什么说明符都不写，会失败。通配版本拒绝。许可证是白名单。`yanked = "deny"`。cargo-deny 0.22 里 `unmaintained` / `unsound` 的最严级别是 `all`。

#### 没有 `supply-chain/` 时

- 已有 `supply-chain/config.toml`：`cargo vet --locked` 用调用方的策略。
- 没有目录，也没有第三方依赖：临时空策略，真跑 `cargo vet`。
- 没有目录，但每个第三方依赖都是 `git+https://github.com/burncloud/<仓库>`，仓库名只有一段且不是 `.` 或 `..`，后面只允许 `.git`、`?rev=` / `?tag=` 和 `#` 十六进制 sha：按统一策略写入豁免后再跑。`../`、百分号编码、别的主机或 `burncloud-evil` 这种 owner 都不会被信任。crates.io 上的同名包也不会。
- 还有其他第三方 crate：失败。请 `cargo vet init` 并提交 `supply-chain/`，或 `cargo vet import mozilla` 后再 certify。

### 4. 接口与能力 `api.yml`

| job | 做什么 |
| --- | --- |
| `semver` | `cargo semver-checks --baseline-rev`。`auto` 在 pull request 上用 base sha，否则用最新 tag。基线上没有该清单时视为新 crate，说明后跳过。库包名单用基线和当前的 `cargo metadata`，不解析 semver-checks 的报错，也不按 `publish` 排除。两边都有的用 `--package` 逐个对比。只在当前有的输出「新增包，无基线」并跳过。基线有、当前没有、且包名恰好是 `burncloud-template` 时，输出「模板占位包已移除」并跳过。这个名字是模板占位包，从未被依赖。匹配是全名，不用前缀或通配。其它删除仍直接失败。不按 `publish` 豁免。 |
| `capabilities` | 只打印能力报告，不阻断。非测试代码里没有 `reason` 的 `#[allow]` 由 lint 层的 clippy 拒绝。 |

能力路线图：

1. 现在：报告 `std::fs`、`std::net`、`std::process`、`std::env`、`std::thread`、`std::os` 以及对应的 tokio 路径。报告不阻断。非测试代码里不写理由的 `allow` 放在 clippy 里拒绝。
2. 下一步：把报告和一份受保护的能力清单对比，未声明的 `std::fs` / `net` / `process` 直接失败。
3. 再下一步：用 capability crate 或 sandbox 表达能力，而不是只靠文本扫描。

### 5. 防作弊 `protect.yml`

不 checkout 调用方仓库，不执行调用方代码。变更列表来自 compare API。`Cargo.toml` 的受保护表用 contents API 读文本再比较。

默认路径只写在 [`scripts/check-protected-paths.sh`](scripts/check-protected-paths.sh)。required workflow 不会传入 `protected-paths`，输入为空时脚本使用这份默认列表。非空输入会整份替换默认列表，不是追加。当前默认值包括 `.github/`、`.cargo/`、`vendor/`、`contracts/`、`supply-chain/`、clippy/rustfmt/deny 配置、`rust-toolchain`、`rust-toolchain.toml`、`unsafe-crates.txt`、删除仓库根 `Cargo.toml`，以及 `Cargo.toml[lints]` 语义校验：仓库根 `Cargo.toml` 和自带 `[workspace]` 表的独立清单用 TOML 解析器比较改前改后的 `lints`、`workspace.lints`、`patch`、`replace`（非根清单新增或删除 `[workspace]` 表也失败）；新增、重命名或复制得到的非根成员清单必须写 `[lints]` 且恰好为 `workspace = true`，同时不得改动 `workspace.lints`、`patch`、`replace`；已存在的非根成员清单只要这四项未变（或原缺 `[lints]` 时改为 `workspace = true`）即放行，删除或改写已有 `[lints]` 失败，`modified` 状态下旧文本为空失败关闭；被整份删除（`removed`）的非根成员清单直接放行。`build.rs` 不在默认列表里；要保护它就传一整份新的路径列表。

豁免只在 `github.repository` 和 `job.workflow_repository` 都是 `burncloud/ci` 时生效。把工作流复制到别的仓库再用相对路径引用，不会再被当成源仓库。fork 上的 `github.repository` 仍是 base 仓库；如果 workflow 也来自 `burncloud/ci`，这次豁免仍会生效。跨仓库的真实行为还要用一个外部 crate 仓库核对。调用方用 `@latest`；要钉死就用 `vX.Y.Z` 或 40 位 SHA。

`protected-paths` 只在 `pull_request` 上比较 diff，push 和 `merge_group` 不跑这个 job。

### 6. 只放行 Rust 仓库文件

`rust.yml` 里的 `rust-only` job 直接跑 [`scripts/check-rust-only.sh`](scripts/check-rust-only.sh)，不另起嵌套工作流。它用 `git ls-files -s` 扫描调用方仓库的已跟踪条目，只认白名单，没有黑名单。index mode `160000` 的子模块和 mode `120000` 的符号链接不论名字一律失败。

放行：`*.rs`；`Cargo.toml`、`Cargo.lock`；`rust-toolchain`、`rust-toolchain.toml`；所有 `*.toml`；`supply-chain/` 下的 `*.lock`；`*.md`；`.github/` 下的 `*.yml`、`*.yaml`，以及 `.github/CODEOWNERS`；直接位于名为 `migrations` 的目录里的 `*.sql`（`migrations/*.sql` 和 `**/migrations/*.sql`）；`.gitignore`；`Dockerfile`、`.dockerignore`（按确切文件名匹配，区分大小写，根目录与子目录均放行）；仓库根目录的 `compose.yaml`、`compose.yml`、`docker-compose.yml`、`docker-compose.yaml`、`.env.example`；`docker/` 下的 `*.example`、`*.sql`；`LICENSE`、`LICENSE-MIT`、`LICENSE-APACHE`、`LICENSE.md`、`LICENSE.txt`。`migrations` 再下一层的 `.sql`、名字只是包含 `migrations` 的目录，以及 `migrations` 里的其他后缀都不放行。路径都相对仓库根。其余已跟踪文件全部失败，并逐个打印路径。

调用方 job id 是 `rust` 时，检查名是 `rust / rust-only`。本仓库直接触发时是 `rust-only`，`ci.yml` 里另一次调用是 `caller / rust-only`。

豁免和 `protected-paths` 同一条件：`github.repository` 与 `job.workflow_repository` 都是 `burncloud/ci` 时只打印不合规文件，退出码仍是 0。其他仓库会失败。

#### Console 的 Dioxus 资源

仅 `burncloud/console` 可以使用 [附件清单](scripts/console-web-assets.txt) 中的 48 个 Git 文件。清单来自共享工作流版本。检查会逐项比对文件模式、对象 ID、暂存区阶段和路径。新增或修改资源后，须对变动项重新审核。其他仓库、符号链接和可执行文件无法复用这些授权。

[Console #39](https://github.com/burncloud/console/pull/39) 首次引入独立包 `web/dioxus/Cargo.toml`。根包没有可继承的工作区配置。仅对该 PR 已审核的提交允许独立包设置 `unsafe_code = "forbid"`。原有的配置修改、依赖覆盖与工作区保护继续执行。

### 7. PR 大小

`rust.yml` 里的 `pr-size` job 直接跑 [`scripts/check-pr-size.sh`](scripts/check-pr-size.sh)，不另起嵌套工作流。它用 `git -c diff.renames=true diff --numstat <base>...<head>` 统计相对 PR base 的新增加删除行数。计入行数超过 1000 失败，生成文件不计；一个 PR 只做一件事。超过上限时向错误输出打印一条 `::error::`，写明计入行数和上限，并退出 1。小于等于 1000 退出 0。`diff.renames=true` 钉死重命名检测，纯重命名计 0 行，避免在 `diff.renames=false` 时被记成删除加新增。不计入任意目录下的 `Cargo.lock`，以及路径分量恰好为 `supply-chain` 的目录下的文件。这两类是 cargo 和 cargo-vet 生成的锁文件与审查库，不是手写改动。`numstat` 为 `-` 的二进制文件单独列出，不计入行数。打印总行数和每个计入文件的行数。只在 `pull_request` 上运行，`push` 和 `merge_group` 不跑。

调用方 job id 是 `rust` 时，检查名是 `rust / pr-size`。本仓库直接触发时是 `pr-size`，`ci.yml` 里另一次调用是 `caller / pr-size`。#28 上这三条都在 `pull_request` 成功，`integration_id` 是 `15368`，所以写进 [docs/rulesets/ci-main.json](docs/rulesets/ci-main.json)。计入行数超过 1000 失败，生成文件不计；一个 PR 只做一件事。router、billing、template、next、commerce 用的 [docs/rulesets/crate-main.json](docs/rulesets/crate-main.json) 不含这些名字，调用方仓库失败不挡合并。

Console #39 的首次迁移单独记录了 8,535 行的审批。只对该仓库、该 PR、指定基线与提交生效，仍然打印完整计数。更换任何一项将恢复 1,000 行上限。

### 8. PR 正文

`rust.yml` 里的 `pr-body` job 直接跑 [`scripts/check-pr-body.sh`](scripts/check-pr-body.sh)，不另起嵌套工作流。只在 `pull_request` 上运行，`push` 和 `merge_group` 不跑。运行时请求 `GET /repos/{owner}/{repo}/pulls/{number}` 读取当前正文，不用事件 payload 里的旧正文。编辑正文后重跑这次检查会读到新内容。只改正文不会自动触发；调用方要在 `pull_request.types` 里保留 `opened`、`synchronize`、`reopened`，并加上 `edited`。正文放进环境变量 `PR_BODY` 再交给脚本，不拼进 shell。

ATX 标题行才算：行首最多 3 个空格，接着 1 到 6 个 `#`，再一个空格，内容去掉首尾空白和可选的收尾 `#` 后必须正好是「修正了哪些旧问题」。标题文字前后的空白先去掉，行内多几个空格仍然算。正文里的 CR 先去掉，CRLF 和 LF 一样。围栏代码块里的同名行不算。HTML 注释里的同名行也不算，注释可以跨行；先按围栏切，围栏外再去掉 `<!--` 到 `-->`，没闭合的注释一直算到正文结尾。没有这个标题就失败，并输出一句中文原因。

`check-pr-body` 是布尔输入，默认 `true`。调用方传 `false` 就跳过，调用方工作流名叫 `Rust` 也一样。直接触发时 `workflow_call` 不会填这个默认值，输入是空的。空值和布尔 `false` 在 GitHub 表达式里宽松相等，都变成 0，所以不能写 `inputs.check-pr-body != false`，否则直接触发会被跳过。job 条件是 `github.event_name == 'pull_request' && toJSON(inputs.check-pr-body) != 'false'`。`toJSON` 把空值写成 `null`、把 `false` 写成 `false`，只有显式 `false` 会跳过。调用方这样关掉：

```yaml
jobs:
  rust:
    uses: burncloud/ci/.github/workflows/rust.yml@latest
    with:
      check-pr-body: false
```

令牌需要 `pull-requests: read`。调用方 job id 是 `rust` 时，检查名是 `rust / pr-body`。本仓库直接触发时是 `pr-body`，`ci.yml` 里另一次调用是 `caller / pr-body`。#28 上这三条都在 `pull_request` 成功，`integration_id` 是 `15368`，所以写进 [docs/rulesets/ci-main.json](docs/rulesets/ci-main.json)。仅 ci 仓库必过，调用方仓库只报红。router、billing、template、next、commerce 用的 [docs/rulesets/crate-main.json](docs/rulesets/crate-main.json) 不含这些名字。

### 9. 非 Unix 目标

`rust.yml` 里的 `non-unix` job 直接跑 [`scripts/run-non-unix.sh`](scripts/run-non-unix.sh)，不另起嵌套工作流。默认对所有调用方开启，不读 `inputs.targets`，调用方不用再传 windows 目标。

运行器是 `ubuntu-24.04`。目标是 `x86_64-pc-windows-gnu`（`cfg(not(unix))` 成立）。脚本在目标还没安装时执行 `rustup target add`。即使只执行 `cargo check`，`ring` 等依赖的构建脚本仍需编译目标平台的 C 代码。GitHub 托管的 Linux 运行器缺少 `x86_64-w64-mingw32-gcc` 或 `x86_64-w64-mingw32-ar` 时，脚本通过 apt 安装 `gcc-mingw-w64-x86-64-posix` 并验证这两个工具。本地和自托管运行器需自行准备所需的交叉编译工具。

`cargo check` 与 clippy 都覆盖全部 target，这样集成测试里的 `cfg` 也会被编译。`cargo check` 写成一条：

```bash
cargo check --locked --workspace --all-features --all-targets --target x86_64-pc-windows-gnu
```

clippy 不把 `--all-targets` 和 lint 写在同一条命令里。一条命令只能带一组 lint，测试里放行的 `unwrap`、`expect`、`panic!` 会误伤调用方。参数仍是 [`scripts/run-clippy.sh`](scripts/run-clippy.sh) 里现有的分组，不另写。各次都加上同一个 `--target`。有库时单独跑 `--lib`（严格组加 `-D missing_docs`），有二进制/example/bench 时跑其余非测试目标（严格组），存在测试目标时再跑 `--tests`（放宽组，`--tests` 包含集成测试）。合起来等于 `--all-targets`。

不跳过。`targets` 为空也跑。工作目录没有 `Cargo.toml` 则失败，不当成跳过。job 的 `needs` 是 `resolve`，条件和 `lint`、`test` 相同：resolve 成功或被跳过才跑。

调用方 job id 是 `rust` 时，检查名是 `rust / non-unix`。本仓库直接触发时是 `non-unix`，`ci.yml` 里另一次调用是 `caller / non-unix`。这三条写入 [docs/rulesets/ci-main.json](docs/rulesets/ci-main.json)。`rust / non-unix` 也写入 [docs/rulesets/crate-main.json](docs/rulesets/crate-main.json)，因为每个调用方都会跑。仓库里的规则集 JSON 保持 `disabled`。本变更不调用 API 改任何已生效的规则集。

反例不放进 `tests/fixture`，避免默认工作目录和所有调用方变红。[`scripts/test-non-unix.sh`](scripts/test-non-unix.sh) 临时做一个 crate：`install_exit_signal` 只在 `cfg(unix)` 下存在，`tests/exit_signal.rs` 调用它。宿主上 `cargo check --all-targets` 通过；对这个 windows 目标不带 `--all-targets` 也通过，因为那时不编译集成测试；`run-non-unix.sh` 失败，输出里有 `install_exit_signal`。同一脚本再对 `tests/fixture` 跑一遍，应当通过。

## 本仓库自测

[`tests/fixture`](tests/fixture) 带 proptest、`fuzz/`、`supply-chain/`，以及 `[lints.rust] unsafe_code = "forbid"`。`ci.yml` 用 `uses` 加 `with` 调用 `rust.yml` 两次：一次打开 proptest、fuzz、mutants，并把 semver 基线设为 `9236264ec7b8a7b22c622fd0d0ad69c495b15348`；一次把 `targets` 设为 `wasm32-wasip2`、三个开关关闭。另用相对路径 `./` 直接调用本仓库的嵌套工作流：`postgres` 调用 `./.github/workflows/test.yml`（`working-directory` 是 [`tests/postgres`](tests/postgres)，`postgres` 和 `run-mutants` 都为 true；这个 crate 的测试在没有 `DATABASE_URL` 时失败，`mutants` 的基线会跑到它），`protect-self` 调用 `./.github/workflows/protect.yml`，`lint-self` 调用 `./.github/workflows/lint.yml`，`supply-chain-self` 调用 `./.github/workflows/supply-chain.yml`，`api-self` 调用 `./.github/workflows/api.yml`（`semver-baseline` 设为 `9236264ec7b8a7b22c622fd0d0ad69c495b15348`）。`rust.yml` 自己的 `pull_request` 触发仍会再跑一遍默认输入。只有 `burncloud/ci` 在没有根 `Cargo.toml` 时会回退到 `tests/fixture`。

## 本地复现

需要 bash、jq、python3，以及和 `rust-toolchain.toml` 一致的工具链。

```bash
cargo fmt --all --check
bash scripts/run-clippy.sh tests/fixture
python3 scripts/check-comments.py .
bash scripts/check-unsafe.sh tests/fixture
python3 scripts/check-rustfmt-skip.py .
cargo test --locked --workspace --all-targets --all-features
cargo test --locked --workspace --doc
RUSTDOCFLAGS='-D warnings' cargo doc --locked --workspace --no-deps --all-features
cargo deny --config deny.toml --manifest-path tests/fixture/Cargo.toml check
cargo audit
bash scripts/run-cargo-vet.sh tests/fixture
bash scripts/scan-capabilities.sh tests/fixture
bash scripts/test-semver-checks.sh
bash scripts/check-reusable-uses.sh .github/workflows
bash scripts/test-reusable-uses.sh
bash scripts/test-rust-only.sh
bash scripts/test-pr-size.sh
bash scripts/test-rustfmt-skip.sh
bash scripts/test-exhaustive-lints.sh
bash scripts/test-pr-body.sh
bash scripts/test-workflow-interface.sh
bash scripts/test-non-unix.sh
bash scripts/test-mutants.sh
shellcheck scripts/*.sh
actionlint -shellcheck "$(command -v shellcheck)"
python3 scripts/check-rulesets.py
bash scripts/check-pinned-ref.sh latest
```

## 下一步

`burncloud/template` 提交 `rust-toolchain.toml`、`Cargo.lock`，并按上面的并发配置引用 `@latest`。要钉死某一次发布就改用 `vX.Y.Z` 或 40 位 SHA。有非 burncloud 的第三方依赖时要提交 `supply-chain/`。清单仓库保持公开，按 [docs/org-ruleset.md](docs/org-ruleset.md) 配单仓库规则集和 CODEOWNERS。`uses` 调用的检查名已经在 template 上看到，是 `rust / lint / fmt` 这种三段式。组织级 required workflow 仍是升级到 Team 之后的选项，注入后的检查名还没核对。
