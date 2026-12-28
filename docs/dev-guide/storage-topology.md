# 存储拓扑与 NAS 隔离规范

状态：**架构口径（2026-12-28 拍板）**。本文定义 qtcloud-gitea 上云后的三类存储职责、NAS 目录隔离规范、OSS 前缀规划，以及本地实例与云端的对应关系。Terraform 当前实现与目标规范的差异见第 6 节，代码改造另起，不在本文档内完成。

## 1. 总原则：三类存储并存，职责不混

| 存储 | 职责 | 不允许做什么 |
|---|---|---|
| **RDS PostgreSQL** | 数据库：用户/组织、仓库元数据、Issue/PR、权限、Webhook、Token 哈希 | 不存 Git 对象与附件文件 |
| **NAS（NFS POSIX）** | **Git bare 仓库的在线权威存储**，以及切换 OSS 前的运行时数据/资产过渡区 | 不用 OSSFS/对象存储替代 Git 仓库目录；不与其他应用混用目录 |
| **OSS（S3 兼容）** | 增长型对象资产：LFS、附件、头像、仓库头像、包、Actions 日志/产物；备份、Git Bundle 中继、CI 归档 | 不直接挂载为 `repositories/`，不承载需要文件锁/原子 rename 的 Git 裸仓 |

可重建态（bleve 索引、队列、Session、临时文件）放实例本地盘或 NAS 均可；索引丢失可重建。多实例/高可用时这些状态需要 Redis 与共享存储，当前单实例（FC 最大实例数 1）不涉及。

核心约束来自 Gitea 官方：**Git 仓库只能放在 POSIX 文件系统（本地盘/NFS），不能放对象存储**；OSS 承接的是仓库之外的资产。NAS 与 OSS 不是二选一，而是按数据形态分工。

## 2. NAS 隔离规范（重点）

### 2.1 独占目录前缀

共享 NAS 文件系统按**环境独立**：一个环境使用一个单独的 NAS 文件系统（当前只有 prod，即一个生产 NAS；未来开 staging 时另建独立 NAS，而不是在同一 NAS 里建环境子目录）。在该环境自己的 NAS 上，qtcloud-gitea 只允许读写自己的独占根：

```text
<NAS 挂载点，容器内当前为 /mnt/gitea>
└── qtcloud-gitea/                       # 本应用在该环境 NAS 上的独占根
    ├── repositories/                    # Git bare 仓库（NAS 的核心长期职责）
    │   └── <org>/<repo>.git
    ├── data/                            # Gitea APP_DATA_PATH
    │   ├── conf/                        # 可选：文件型 app.ini（密钥优先走环境变量）
    │   ├── lfs/                         # 未切 OSS 前的 LFS 过渡目录
    │   ├── attachments/                 # 未切 OSS 前的附件过渡目录
    │   ├── avatars/                     # 用户头像
    │   ├── repo-avatars/                # 仓库头像
    │   ├── packages/                    # 软件包
    │   ├── actions_log/                 # Actions 日志
    │   ├── actions_artifacts/           # Actions 产物
    │   ├── indexers/issues.bleve/       # 可重建索引
    │   ├── queues/                      # 队列
    │   ├── sessions/                    # 会话
    │   ├── tmp/local-repo/              # 临时克隆
    │   └── home/                        # 运行用户 HOME（.gitconfig）
    └── log/                             # 运行日志
```

规范要点：

1. **一环境一 NAS，NAS 内再用 `qtcloud-gitea/` 独占根隔离应用**：环境隔离由独立 NAS（及独立 RDS/OSS 凭据）保证，不靠目录层；同一 NAS 若还挂给别的应用，它们只能访问各自的前缀，禁止进入 `qtcloud-gitea/`。
2. **固定 UID/GID**：FC 挂载的 `user_id/group_id`（Terraform 变量 `fc_nas_user_id/fc_nas_group_id`）与 entrypoint `chown` 的 `USER_UID/USER_GID` 必须一致，保证多实例/重建后权限不变。
3. **NFS 语义**：优先 NFSv4.0；确认文件锁、原子 rename、写后读一致性满足 Git 要求。已知默认挂载的 NFS 在多副本写后读上可能有可见性延迟，因此当前**保持单实例（最大实例数 1）**，不做多副本共享写。
4. **挂载是启动硬依赖**：NAS 未挂载成功时不得让 Gitea 向容器本地空目录初始化仓库；entrypoint 应检查关键目录所在挂载点可写，失败即退出。
5. **不使用 OSSFS 托管仓库**：OSS 挂载点（FC `oss_mount_config`）只用于只读/归档类辅助，不映射到 `repositories/`。

### 2.2 最小目录初始化

容器 entrypoint 负责幂等创建上述目录并 chown（现有 `src/provider/entrypoint.sh` 已建立 `data/conf`、`repositories`、`lfs`、`attachments`、`indexers`、`sessions`、`avatars` 等，需按新根调整基础路径）。目录属主与运行用户一致，不以 root 长期运行 Gitea 进程。

## 3. OSS 桶与前缀规范

数据桶：`qtcloud-gitea-data`（Terraform `var.oss_bucket_name`，已建桶与 FC 访问 RAM 策略）。

```text
oss://qtcloud-gitea-data/
├── lfs/                  # Git LFS 对象（Gitea [lfs] S3 后端）
├── attachments/          # Issue/Release 附件（[attachment] S3 后端）
├── avatars/              # 用户头像（[picture] 或 storage 后端）
├── repo-avatars/         # 仓库头像
├── packages/             # 通用软件包（Maven/npm/容器等，[packages]）
├── actions-logs/         # Actions 日志
├── actions-artifacts/    # Actions 产物
├── backups/              # gitea dump 全量备份（数据库 SQL + 文件清单）
├── bundles/              # GitHub Relay 的 Git Bundle 异步中转
└── ci/                   # CI 归档
```

接入要点：

- Gitea 每类资产可独立配置 `STORAGE_TYPE = s3`，endpoint 用阿里云 OSS 的 S3 兼容端点，凭据用 FC RAM 角色或最小权限 AK/SK（不写入仓库）；同一桶用不同前缀区分，也可按类拆桶。
- 切换顺序建议：先保持 NAS 本地运行 → 配置 OSS 后端到新前缀并验证上传/下载 → 用 Gitea 存储迁移能力搬旧对象 → 验证后清理 NAS 上的旧资产目录。**第一次上云不强制立刻切 OSS**，LFS/附件初期留在 NAS 的 `data/` 下也可运行；OSS 前缀是目标规范，按数据量启用。
- `backups/` 与 `bundles/` 不经过 Gitea 在线存储配置，由备份任务与 Relay 直接写 OSS。
- 桶默认私有；对外分发（如 Release 附件直链）用 Gitea 代理或短期签名 URL，不开公共读。

## 4. 本地实例与云端的对应

本地实例（`~/gitea-data`，SQLite + 本地磁盘，main 开发快照）仅作研究/演练，**数据不迁移上云**；云端用稳定 release 从零初始化。概念对应：

| 类别 | 本地 | 云端 |
|---|---|---|
| 数据库 | `~/gitea-data/data/gitea.db`（SQLite） | RDS PostgreSQL `qtcloud_gitea` |
| Git 仓库 | `~/gitea-data/data/gitea-repositories/<org>/<repo>.git` | 该环境 NAS `qtcloud-gitea/repositories/<org>/<repo>.git` |
| LFS/附件/头像/包 | `~/gitea-data/data/<类>/` | 过渡期 NAS `qtcloud-gitea/data/<类>/`；目标 OSS 前缀 |
| 索引/队列/会话 | `~/gitea-data/data/indexers|queues|jwt` | NAS/实例本地对应目录，可重建 |
| 配置与密钥 | `~/gitea-data/custom/conf/app.ini` | FC 环境变量 + NAS `data/conf/`；密钥走密钥管理，不进 Git |
| 备份/中继 | 临时 dump zip | OSS `backups/`、`bundles/` |
| 访问入口 | `http://127.0.0.1:3000` | 网关 `https://api.quanttide.com/qtcloud-gitea` → 适配层 → FC/常驻引擎 |

## 5. 直接上云的初始化顺序（无历史数据迁移）

1. 固定与云端一致的**稳定 release** 镜像（不用本地 main 快照）；确定计算形态（当前 Terraform 为 FC 自定义容器 + 最大实例 1）。
2. Terraform 铺 RDS、NAS、OSS、FC、RAM、VPC；按第 2、3 节规范落地 NAS 根目录与 OSS 前缀。
3. 首次启动用 `INSTALL_LOCK=true` + 环境变量注入 RDS 连接、`SECRET_KEY/INTERNAL_TOKEN/JWT/LFS secret`、`ROOT_URL`；数据库由 Gitea 自动建表。
4. 创建管理员与 `qtcloud` 机器账号、最小权限 PAT；关闭公开注册。
5. 部署/配置适配层 provider 与网关登记（`api.quanttide.com/qtcloud-gitea`），网关只挂适配层一个后端。
6. 用 `gt`/`qtcloud-gitea` 验收：建仓 → issue → `git push`/`clone` → LFS → 附件上传，并回读确认数据落在 RDS、该环境 NAS 的 `qtcloud-gitea/repositories`、OSS（如已切换）。
7. 本地实例保留为研究环境，不与云端双向同步。

## 6. 与当前 Terraform 实现的差异（待改造，不在本文档提交）

现状（`manifests/terraform`，2026-12-28）：

- NAS 挂载到容器 `/mnt/gitea`，`locals.tf` 的 `gitea_app_dir = /mnt/gitea/${var.project}-${var.environment}`，当前 prod 实际目录为 `/mnt/gitea/qtcloud-gitea-prod`（平铺命名，**还没有统一的 `qtcloud-gitea/` 独占根**；环境隔离目前靠 `project-env` 命名与独立 NAS，而非目录内分层）。
- 所有 `GITEA__*` 数据路径（`repositories`、`lfs`、`attachment`、`avatars`、`packages` 等）都指向该 NAS 目录；OSS 桶与 RAM 策略已建，但 Gitea 尚未配置 S3 存储后端。
- FC HTTP 触发器当前为 `disableURLInternet=true`（内网-only）；新网关方案要求经适配层回源，触发器是否保留公网 URL 取决于适配层与 FC 是否同 VPC（推荐适配层同 VPC 走内网，继续关闭公网 URL）。

待改造项（下一轮 Terraform/entrypoint）：

1. `gitea_app_dir` 调整为 `/mnt/gitea/qtcloud-gitea`（一环境一 NAS，根下不再带环境层）；entrypoint 基础路径同步。由于线上当前无 Gitea 函数、无真实数据，可直接用新前缀初始化，不涉及旧目录迁移；若未来已有数据再改前缀，需先停服并整体移动 NAS 目录。
2. 按启用计划给 `lfs/attachment/packages/picture` 增加 OSS S3 环境变量与 RAM 权限，未启用的仍留 NAS。
3. 明确适配层部署位置（同 VPC 的 FC 或常驻服务）与网关后端地址，再写网关登记；当前线上无 Gitea FC，不预造地址。
4. 计算形态若从 FC 改为常驻容器 + 云盘，仓库可离开 NAS，但第 2 节目录隔离与第 3 节 OSS 规范继续适用。

## 7. 备份与恢复要点

- **数据库**：RDS 自动备份；额外定期 `gitea dump`（`-d postgres` 可生成 PG 语法 SQL）到 OSS `backups/`，备份窗口停写或在低峰执行保证 SQLite/文件一致性（云端为 PG + NAS，建议用 Gitea dump 统一打包库与文件）。
- **Git 仓库**：NAS 快照 + OSS `bundles/` 关键仓 Bundle 双保险；NAS 快照是主要恢复手段。
- **恢复演练**：定期在隔离环境从 OSS 备份恢复到临时 RDS + NAS 前缀，验证可用；恢复时密钥（SECRET/INTERNAL/JWT/LFS）必须与备份时一致或接受 token/2FA 失效。
- 备份不含明文密码与 PAT；密钥另行保存在密钥管理系统。
