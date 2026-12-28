# 存储拓扑与 NAS 隔离规范

状态：**架构口径（2026-12-28 拍板）**。本文定义 qtcloud-gitea 上云后的三类存储职责、NAS 目录隔离规范、OSS 前缀规划，以及本地实例与云端的对应关系。Terraform 当前实现与目标规范的差异见第 6 节，代码改造另起，不在本文档内完成。

## 1. 总原则：三类存储并存，职责不混

| 存储 | 职责 | 不允许做什么 |
|---|---|---|
| **RDS PostgreSQL** | 数据库：用户/组织、仓库元数据、Issue/PR、权限、Webhook、Token 哈希。使用该环境的 RDS 实例，在其上建独立库 `qtcloud_gitea` 与独立 DBOwner 账号 | 不存 Git 对象与附件文件；不与其他服务共用 database/账号 |
| **NAS（NFS POSIX）** | **Git bare 仓库的在线权威存储**，以及切换 OSS 前的运行时数据/资产过渡区；qtcloud-gitea 在该环境使用独占 NAS，挂载 `/mnt/qtcloud-gitea` | 不用 OSSFS/对象存储替代 Git 仓库目录；不与其他应用共用文件系统 |
| **OSS（S3 兼容）** | 增长型对象资产：LFS、附件、头像、仓库头像、包、Actions 日志/产物；备份、Git Bundle 中继、CI 归档 | 不直接挂载为 `repositories/`，不承载需要文件锁/原子 rename 的 Git 裸仓 |

可重建态（bleve 索引、队列、Session、临时文件）放实例本地盘或 NAS 均可；索引丢失可重建。多实例/高可用时这些状态需要 Redis 与共享存储，当前单实例（FC 最大实例数 1）不涉及。

核心约束来自 Gitea 官方：**Git 仓库只能放在 POSIX 文件系统（本地盘/NFS），不能放对象存储**；OSS 承接的是仓库之外的资产。NAS 与 OSS 不是二选一，而是按数据形态分工。

## 2. NAS 命名与隔离规范（重点）

### 2.1 环境隔离是第一原则

**不同环境（prod/staging/dev）的有状态资源必须物理隔离**：每个环境一个 RDS 实例、一个 NAS、独立 OSS 桶（或独立桶前缀与凭据）；禁止跨环境共用数据库实例/NAS，也不在同一 NAS 内用环境子目录模拟隔离。当前只有 prod。

**同一环境内按服务做逻辑隔离**：多个服务共享该环境的 RDS 实例，但每个服务使用独立 database + 独立最小权限账号（qtcloud-gitea 为库 `qtcloud_gitea` + DBOwner 账号，即当前 Terraform 引用平台 prod RDS 的形态，**这是目标状态，不要求数据库实例独占**）；NAS 若为服务独占则用独立挂载点，若共享则用应用前缀；OSS 用桶内前缀隔离。

在 NAS 侧，qtcloud-gitea 使用该环境一个**独占 NAS**（不与其他应用共享文件系统），命名与挂载如下：

| 层 | 命名（prod 示例） | 说明 |
|---|---|---|
| NAS 实例名 | `qtcloud-gitea-prod` | 云资源命名，带应用与环境 |
| 远端导出目录 | `/qtcloud-gitea`（或独占整盘时 `/`） | NAS 内导出路径，以 `/` 开头 |
| 容器挂载点 | `/mnt/qtcloud-gitea` | 固定挂载点，全应用统一 |
| Gitea 数据根 | `/mnt/qtcloud-gitea` | `GITEA_WORK_DIR` / `APP_DATA_PATH` 根 |

命名习惯：挂载点按「应用名」命名为 `/mnt/<app>`（数据盘常用 `/data/<app>`），**不使用 `/mnt/gitea/qtcloud-gitea` 这类语义重复的两层**；`/mnt` 放外部挂载、服务数据也可用 `/srv` 或 `/data`，但全仓统一选 `/mnt/qtcloud-gitea`。只有在「多应用共用一个共享 NAS」时才用 `/mnt/nas/<app>` 前缀模式——本应用已确定一环境一独占 NAS，不采用该模式。

### 2.2 挂载点内目录结构

```text
/mnt/qtcloud-gitea/                      # = NAS 挂载点 = Gitea 工作根
├── repositories/                        # Git bare 仓库（NAS 的核心长期职责）
│   └── <org>/<repo>.git
├── data/                                # Gitea APP_DATA_PATH
│   ├── conf/                            # 可选：文件型 app.ini（密钥优先走环境变量）
│   ├── lfs/                             # 未切 OSS 前的 LFS 过渡目录
│   ├── attachments/                     # 未切 OSS 前的附件过渡目录
│   ├── avatars/                         # 用户头像
│   ├── repo-avatars/                    # 仓库头像
│   ├── packages/                        # 软件包
│   ├── actions_log/                     # Actions 日志
│   ├── actions_artifacts/               # Actions 产物
│   ├── indexers/issues.bleve/           # 可重建索引
│   ├── queues/                          # 队列
│   ├── sessions/                        # 会话
│   ├── tmp/local-repo/                  # 临时克隆
│   └── home/                            # 运行用户 HOME（.gitconfig）
└── log/                                 # 运行日志
```

规范要点：

1. **一环境一 NAS、一 NAS 一应用、挂载点即应用名**：环境隔离靠独立 NAS，应用隔离靠独占文件系统与 `/mnt/qtcloud-gitea` 挂载点；不再有 `qtcloud-gitea/` 子前缀（挂载点本身已经是它）。
2. **固定 UID/GID**：FC 挂载的 `user_id/group_id`（Terraform 变量 `fc_nas_user_id/fc_nas_group_id`）与 entrypoint `chown` 的 `USER_UID/USER_GID` 必须一致，保证重建后权限不变。
3. **NFS 语义**：优先 NFSv4.0；确认文件锁、原子 rename、写后读一致性满足 Git 要求。已知默认挂载的 NFS 在多副本写后读上可能有可见性延迟，因此当前**保持单实例（最大实例数 1）**，不做多副本共享写。
4. **挂载是启动硬依赖**：NAS 未挂载成功时不得让 Gitea 向容器本地空目录初始化仓库；entrypoint 应检查 `/mnt/qtcloud-gitea/repositories` 所在挂载点可写，失败即退出。
5. **不使用 OSSFS 托管仓库**：OSS 挂载点（FC `oss_mount_config`）只用于只读/归档类辅助，不映射到 `repositories/`。

### 2.3 最小目录初始化

容器 entrypoint 负责幂等创建上述目录并 chown（现有 `src/provider/entrypoint.sh` 已建立 `data/conf`、`repositories`、`lfs`、`attachments`、`indexers`、`sessions`、`avatars` 等，需把基础路径从旧的 `GITEA_WORK_DIR` 默认 `/data/git` 对齐到 `/mnt/qtcloud-gitea`）。目录属主与运行用户一致，不以 root 长期运行 Gitea 进程。

## 3. OSS 桶与前缀规范

数据桶：`qtcloud-gitea-data-prod`（按环境独立命名；当前 Terraform 变量 `var.oss_bucket_name` 的实际值以变量/状态为准，旧文档写作 `qtcloud-gitea-data`，改造时统一为带环境后缀）。FC 访问 RAM 策略已按该桶配置。

```text
oss://qtcloud-gitea-data-prod/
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
| Git 仓库 | `~/gitea-data/data/gitea-repositories/<org>/<repo>.git` | 该环境独占 NAS，`/mnt/qtcloud-gitea/repositories/<org>/<repo>.git` |
| LFS/附件/头像/包 | `~/gitea-data/data/<类>/` | 过渡期 NAS `/mnt/qtcloud-gitea/data/<类>/`；目标 OSS 前缀 |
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
6. 用 `gt`/`qtcloud-gitea` 验收：建仓 → issue → `git push`/`clone` → LFS → 附件上传，并回读确认数据落在 RDS、NAS 的 `/mnt/qtcloud-gitea/repositories`、OSS（如已切换）。
7. 本地实例保留为研究环境，不与云端双向同步。

## 6. 落地状态与剩余改造

### 已落地（provider/v0.1.1，2026-12-28）

- **独占 NAS**：新建 `alicloud_nas_file_system.gitea`（prod，文件系统 ID `000qtr10ec0tvmmk64t`，NFS 性能型）+ VPC 访问组/规则（`10.0.0.0/16` RDWR、`no_squash`）+ 挂载点（主交换机 `vsw-bp1kr21682l6b48uvxpcf`）。
- **挂载收敛**：FC `nas_config` 指向该挂载点并挂到 `/mnt/qtcloud-gitea`；`locals.tf` 的 `gitea_app_dir = /mnt/qtcloud-gitea`，其下直接 `repositories/`、`data/`、`log/`，不再拼 `qtcloud-gitea-prod` 子目录。
- **entrypoint 容错**：NAS 根目录 `chown` 被 NFS 拒绝时只告警不退出（v0.1.1 镜像修复的故障）。
- **数据库**：沿用平台 prod RDS 实例 `pgm-bp138z9baxr9bk50` 上的独立库 `qtcloud_gitea` 与 DBOwner 账号（共享实例 + 独立库即目标）。
- **访问**：触发器当前临时开放公网 URL（`https://qtcloudtea-prod-eqpmuyoyoh.cn-hangzhou.fcapp.run`）供部署验收；已加 `INSTALL_LOCK=true`、`DISABLE_REGISTRATION=true`。

### 剩余改造（未完成）

1. **OSS S3 后端未接入**：桶 `qtcloud-gitea-data` 与 FC RAM 策略已建，但 `lfs/attachment/packages/picture` 仍全部写 NAS。按启用计划补 `GITEA__lfs__STORAGE_TYPE=s3` 等环境变量、OSS endpoint/桶/前缀与 RAM 权限；新环境桶按 `<name>-<env>` 独立（prod 现沿用旧桶名，不强制重命名）。
2. **网关收口**：适配层 provider 与 `api.quanttide.com/qtcloud-gitea` 未建；上线后触发器改回 `disableURLInternet=true`，由同 VPC 适配层回源。网关登记等适配层后端地址确定后再写，不预造。
3. **计算形态验证**：FC 冻结/回收对 cron、队列、后台任务与 NAS 写后读的影响仍需观察；若不稳定，改为常驻容器 + 云盘（仓库可离开 NAS，本规范的目录结构与 OSS 分层继续适用）。
4. **备份恢复演练**：当前仅有 RDS 自动备份与计划中的 dump 到 OSS，尚未做过恢复演练；恢复时密钥（SECRET/INTERNAL/JWT/LFS）必须一致，否则 token/2FA 失效。

## 7. 备份与恢复要点

- **数据库**：RDS 自动备份；额外定期 `gitea dump`（`-d postgres` 可生成 PG 语法 SQL）到 OSS `backups/`，备份窗口停写或在低峰执行保证 SQLite/文件一致性（云端为 PG + NAS，建议用 Gitea dump 统一打包库与文件）。
- **Git 仓库**：NAS 快照 + OSS `bundles/` 关键仓 Bundle 双保险；NAS 快照是主要恢复手段。
- **恢复演练**：定期在隔离环境从 OSS 备份恢复到临时 RDS + NAS 前缀，验证可用；恢复时密钥（SECRET/INTERNAL/JWT/LFS）必须与备份时一致或接受 token/2FA 失效。
- 备份不含明文密码与 PAT；密钥另行保存在密钥管理系统。
