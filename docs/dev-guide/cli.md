# qtcloud-gitea CLI 开发者指南

状态：**草案（CLI 代码尚未创建）**。本文定义 `qtcloud-gitea` 命令行端位的定位、边界、命令面与开发验收方式。文中「已验证」的部分来自 2026-12-28 在本机完成的源码部署与 `gt` 联调；「计划」的部分尚未实现，不得在对外文档里写成现状。

关联文档：

- [Gitea 阿里云部署方案](index.md)：现有 FC + NAS + RDS + OSS 部署架构（其「仅内网触发器」假设与 CLI 跨网络使用存在冲突，见第 8 节）。

## 1. 定位：gt 的量潮外壳，不是第二个 Gitea 客户端

Gitea 官方远程 CLI [`gt`](https://gitea.com/gitea/cli)（gitea-cli，已取代归档的 `tea`）已经覆盖仓库、issue、PR、release、Actions、包管理等实体操作，并提供 `--json` / `--jq` 与 CI 环境变量支持。

`qtcloud-gitea` CLI **不重写这些能力**。它只做上游 CLI 不承担的三类平台侧工作：

1. **身份与端点桥**：把本平台的访问入口（当前为 Gitea 本地机器账号 + PAT，未来可接 `qtcloud-auth`）接到 `gt` 的凭据存储与网关基址，用户不需要手工拼 `localhost` 或内网 FC 地址。
2. **平台资源编排**：把一组原平台操作合成一次幂等调用（建 org + repo + 写平台内文件 + 配 webhook 与分支保护；触发 GitHub 中继同步机制；环境巡检）。
3. **缺口补齐**：`gt` 未覆盖的平台管理面操作（批量账号、配置巡检、审计导出），直接调 Gitea `/api/v1/admin/*`；按仓库 AGENTS「缺口回流，不静默绕过」的规矩，每次临时脚本替代都要记成缺口。

一句话边界：**实体操作归 `gt`，平台资源编排、入口与凭据归 `qtcloud-gitea`。** 本 CLI 不承载「提案箱／调度／事实源」等业务流程语义——那是 `qtcloud-devops` 领域层的定义，由领域命令调用本 CLI 的通用平台能力实现。

## 2. 命名与技术栈（遵循 qtcloud-devops 惯例）

| 项 | 值 |
|---|---|
| 应用仓 | `quanttide/qtcloud-gitea`（适配器仓 `quanttide-gitea` 的子模块，路径 `apps/qtcloud-gitea`） |
| 端位目录 | `src/cli/` |
| Rust crate 名 | `qtcloud-gitea-cli` |
| lib crate 名 | `qtcloud_gitea_cli`（`src/lib.rs`） |
| 二进制名 | `qtcloud-gitea`（`src/main.rs` 只做 clap 分发） |
| edition | 与最新兄弟 CLI 对齐（qtcloud-devops 当前为 2021；新建时核对 `qtcloud-meta` / `qtcloud-crowd` 后取最新惯例） |
| 版本 | 初始 `0.1.0-alpha.1`，**版本号由用户拍板**，不自行跳号；CHANGELOG 小节标题与 Cargo 版本同号 |
| License | Apache-2.0 |

依赖选型遵循兄弟仓 AGENTS 的既定结论：

- 任何**需要网络的 git 操作**（clone/push/fetch/pull 等）通过 `std::process::Command::new("git")` 调用系统 git，不用 `git2` 走网络（缺 credential callback 会认证失败）；`git2`/`gix` 仅限本地只读操作。
- HTTP 客户端用 `ureq`（与 qtcloud-devops 一致），JSON 用 `serde` / `serde_json`，CLI 用 `clap` derive。

## 3. 与 gt 的协作方式

第一版采用**编排 gt 二进制**的方式，不直接依赖 Gitea Go SDK：

- 运行时检测 `gt` 是否在 `PATH`（或 `QTGITEA_GT_BIN` 指定路径）；缺失时 `doctor` 给出官方安装命令，不自动下载安装。
- 对已覆盖的实体操作，`qtcloud-gitea` 生成参数并 `exec gt ...`，stdin/stdout/stderr 直接透传，保证 `--json`、交互行为与退出码不被吞掉。
- 凭据不复制一份：登录成功后写入 gt 的 file credential store（无桌面 keyring 环境显式 `--credential-store file`），后续 gt 自行读取。

已验证的 gt 登录形态（2026-12-28，gt 2.3.0）：

```bash
gt auth login \
  --host http://localhost:3000 \
  --with-token \
  --credential-store file
gt auth status
```

已验证的端到端写操作：

```bash
gt repo create cli-smoke-test --private
gt issue create --repo guo/cli-smoke-test --title "CLI 联调验证"
gt issue list --repo guo/cli-smoke-test
git ls-remote "http://guo:${TOKEN}@localhost:3000/guo/cli-smoke-test.git"
```

要求：服务端 **Gitea 28+**（gt 的最低版本要求）；本地研究用的 main 快照（提交 `6261c24`）满足，产品镜像当前钉 `gitea/gitea:28.5.0`。

## 4. 命令面

### 4.1 首版（最小链路，与 provider 骨架同批）

| 命令 | 行为 | 状态 |
|---|---|---|
| `qtcloud-gitea version` | 打印 CLI 版本（取自 `CARGO_PKG_VERSION`，不另留字面量）；附 gt 版本与服务端版本（可达时） | 计划 |
| `qtcloud-gitea whoami` | 经 `/api/v1/user` 读当前身份并打印：Gitea 登录名、是否管理员、当前 base URL、凭据来源 | 计划 |
| `qtcloud-gitea auth login` | 见第 5 节身份桥 | 计划 |
| `qtcloud-gitea auth status` | 回读配置与 gt 登录状态，不打印 token | 计划 |
| `qtcloud-gitea doctor` | 检查：gt 存在且版本 ≥ 要求、base URL 可达（`/api/healthz`）、token 有效（`/api/v1/user`）、git 可用、credential store 可写；逐项给 `OK/WARN/FAIL` 与修复建议，退出码非零表示有 FAIL | 计划 |

### 4.2 第二版：平台资源编排命令（依赖适配层 provider 与网关落地）

下列命令只组合 Gitea 原生平台操作，不内置提案、裁决或发布流程；写入的文件内容与分支策略若来自上层领域规范，由调用方（或领域 CLI）通过参数/模板提供。

| 命令 | 行为 |
|---|---|
| `qtcloud-gitea repo provision <org>/<repo>` | 幂等完成：建 org（若缺）→ 建私有仓 → 按传入模板写入文件 → 配分支保护 → 注册 webhook 到指定端点 → 回读仓库地址 |
| `qtcloud-gitea repo clone <org>/<repo>` | 用系统 `git clone`，凭据经 gt/credential helper，不把 token 写进 remote URL 持久化 |
| `qtcloud-gitea relay github ...` | 触发/查询 GitHub 中继同步的**平台机制**（同步任务、方向参数、状态回读）；同步方向与权威源规则由上层流程和部署方案约定，不在本命令内裁决 |
| `qtcloud-gitea admin ...` | 仅 `gt` 缺口的平台管理面：批量建机器账号、签发 scoped token、审计导出；每条子命令注明对应上游 issue/缺口 |

### 4.3 明确不做

- 不做 `qtcloud-gitea issue/pr/release ...` 的透传代理命令：这些直接用 `gt`，包一层只制造参数漂移。文档与 `--help` 指向 `gt`。
- 不在 CLI 内实现 Git 智能 HTTP 协议或自带 Git 服务端。
- 不把 token 写进仓库、配置文件明文（除 gt 自己的 `hosts.yml` file store）、shell 历史或日志。

## 5. 配置与身份

配置文件（计划）：`~/.config/qtcloud-gitea/config.toml`，权限 0600：

```toml
default_host = "https://api.quanttide.com/qtcloud-gitea"

[hosts.local]
base_url = "http://localhost:3000"
# 引用 gt file store 中的凭据，不在本文件存 token
credential = "gt-file"

[hosts.prod]
base_url = "https://api.quanttide.com/qtcloud-gitea"
credential = "qtcloud-auth"   # 未来：经身份云交换平台凭据
```

配置优先级（高到低）：命令行参数 → 环境变量 → 配置文件 → 内置默认。

| 环境变量 | 说明 |
|---|---|
| `QTGITEA_API_BASE` | 等价 `--api-base`，默认标准网关 `https://api.quanttide.com/qtcloud-gitea` |
| `QTGITEA_TOKEN` | 直接注入 Gitea PAT（CI 用）；存在时优先于文件凭据，进程结束不落盘 |
| `QTGITEA_GT_BIN` | 指定 gt 二进制路径 |
| `QTGITEA_CONFIG` | 指定配置文件路径 |

身份桥的两阶段：

1. **现阶段（PAT）**：`auth login --host <url> --with-token` 从标准输入读 PAT（不接受命令行参数传 token，避免进 shell 历史与进程列表），校验 `/api/v1/user` 后写入 gt file store，并把该 host 记为默认。机器账号约定沿用部署方案 4.3：账号名 `qtcloud`、非管理员、PAT 由调用方密钥管理保存。
2. **目标态（qtcloud-auth）**：身份云设备流/服务账号 JWT 登录，适配层（provider）负责把身份云令牌换成上游 Gitea 可接受的凭据（PAT 交换或反代头 `X-WEBAUTH-USER`，对应 Gitea 配置 `ENABLE_REVERSE_PROXY_AUTHENTICATION_API`）。CLI 只持有身份云令牌，不直接持有 Gitea PAT。该路径依赖适配层，未落地前文档必须标注为计划。

## 6. 本地开发与测试

```bash
cd src/cli
cargo build
cargo test
cargo fmt --check
cargo clippy --all-targets -- -D warnings
```

本机环境注意：

- git 全局可能挂着本地代理，cargo 拉 crates 失败时报错点是 crates.io 但根因是代理；按兄弟仓惯例给 cargo 命令带 `--config 'http.proxy=""'`，不要用 `env -u http_proxy`（实测无效）。
- 联调基线：本机已从源码构建 Gitea（`~/repos/gitea`，main 快照），数据目录 `~/gitea-data`，`gitea web --work-path ~/gitea-data --config ~/gitea-data/custom/conf/app.ini` 后监听 `127.0.0.1:3000`；管理员 `guo` 的 PAT 在 `~/gitea-data/ADMIN_TOKEN.txt`（0600）。
- 测试不依赖这个常驻实例：HTTP 层用 `TcpListener` 起本地 mock，依次返回约定响应（照 qtcloud-devops `tests/cli.rs` 形态）；只有标注 `#[ignore]` 的端到端测试才打真实实例，由显式命令触发。
- 网络 git 操作的测试用本地裸仓库 + `file://` 或临时 HTTP fixture，不访问公网。

## 7. 发布与版本

- 发布轴：tag 前缀 `cli/`（如 `cli/v0.1.0-alpha.1`），与 `provider/`、`site/`、`lite/` 独立。
- 流水线 `release-cli.yml` 照最新兄弟 CLI：CHANGELOG 版本小节校验（`grep -Fq "## [$VERSION]"`）→ fmt/test/clippy → 平台矩阵打包 → 建 GitHub Release（`-alpha.*` 标 prerelease）。
- 版本号与是否发版由用户决定；未获指令前只在 CHANGELOG 写 `## [Unreleased]`，不打 tag。

## 8. 已拍板决议与待验证项

### 8.1 网关入口（已拍板，2026-12-28）

**决定**：CLI 与未来 lite/studio、agent 统一经标准网关访问，基址遵循仓族前缀惯例：

```text
https://api.quanttide.com/qtcloud-gitea
```

安全模型从旧文档的「FC 内网-only、不绑公网域名」改为**「网关统一鉴权 + VPC 回源」**：

- 公网调用方只接触 `api.quanttide.com`（HTTPS、网关 AuthType ANONYMOUS 由适配层/网关鉴权链把关），不直接接触 FC 触发器地址与 VPC 内网域名。
- 网关后端指向我们自己的**适配层 provider**（无状态），由适配层在 VPC 内访问 Gitea 引擎与数据库；Gitea 的 FC/常驻实例触发器不再需要对公网开放，维持内网或仅允许适配层来源。
- 这同时解决路径前缀问题：传统网关逐条登记 API 无法覆盖 Gitea 的全部路由（页面、API、Git HTTP、静态资源），因此**网关只登记适配层这一个后端，由适配层负责 `/qtcloud-gitea/*` 到上游的路径改写与透传**（含 `Authorization`、`Content-Type`、Git 协议所需的流式 body 与重定向处理）；不在网关登记表里展开 Gitea 全部端点。
- 现状：网关登记正本 `categories/quanttide-platform/scripts/api-gateway/deploy.sh` 中旧的 `qtcloud-gitea-health` 已在 `STALE_APIS` 待清理；线上当前没有 Gitea FC 函数（2026-12-28 核查 20 个函数无 gitea），因此新登记等适配层与后端地址落地后再写入，不提前编造 FC 域名。

### 8.2 待验证项：上游引擎计算形态

Gitea 是带 cron、队列、LFS、WebSocket 的有状态常驻服务，FC 按请求伸缩 + 最大实例 1 + NAS 的组合存在冷启动与冻结恢复风险。适配层（无状态）适合 FC；引擎本身是否改为小规格常驻容器（ECS/ECI/ACK）+ NAS + RDS，需要先做一次冻结/恢复与后台任务实测再决定。此项不阻塞 CLI 文档与适配层骨架开工。

### 8.3 待定时序：身份云

`qtcloud-auth` 的 OIDC/令牌交换可用时间决定第 5 节目标态何时开工；在此之前 CLI 与适配层均以 PAT 过渡，凭据不进仓库与 Terraform 状态。

## 9. 验收判据（首版 CLI 完成的定义）

- `cargo fmt --check`、`cargo clippy -D warnings`、`cargo test` 全绿，mock 测试覆盖：无凭据退出码非零、`whoami` 200 输出字段、401 时明确报错且不打印 token。
- 对本地运行的 Gitea 实例完成一次真实链路：`auth login`（PAT 经 stdin）→ `whoami` → 经 `qtcloud-gitea` 编排 `gt repo create` 建仓 → `gt issue create` → `git ls-remote` 回读成功。
- `doctor` 在故意停掉服务 / 删掉 token / 卸载 gt 三种情况下分别给出对应 FAIL 与修复建议。
- 所有命令 `--help` 不出现未实现的业务子命令空组；未实现能力只在本文与 ROADMAP 中标注。
