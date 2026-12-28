# Gitea 阿里云部署方案

> 配套开发者文档：[全局定位（平台适配器口径）](positioning.md) · [存储拓扑与 NAS 隔离规范](storage-topology.md) · [CLI 端位（qtcloud-gitea）](cli.md)——定位为官方 `gt` 的量潮外壳，含身份桥、命令面与验收判据。

> **架构修订（2026-12-28，已拍板）**：本文第 4.2、9、10 节中「仅 FC 内网触发器、关闭公网 URL、不绑公网入口」的访问模型**被新决议取代**。CLI、lite/studio 与 agent 等跨网络调用方统一经标准网关访问：`https://api.quanttide.com/qtcloud-gitea`，由适配层 provider 在 VPC 内回源 Gitea（「网关统一鉴权 + VPC 回源」）。Gitea 引擎与 FC 触发器本身仍不直接对公网开放。网关不逐条展开 Gitea 路由，只挂适配层这一个后端，路径改写与透传由适配层负责。本文其余基础设施规划（NAS/RDS/OSS/GitHub 中继/Actions）继续有效；引擎是否从 FC 改为常驻容器为待实测项，见 [cli.md 第 8 节](cli.md#8-已拍板决议与待验证项)。

## 1. 建设目标

在阿里云函数计算 FC 上部署自托管 Gitea，为量潮内部项目提供稳定、可控的 Git 仓库服务。

建设目标：

- 在国内提供稳定的 Git 仓库访问和代码协作服务。
- 使用阿里云函数计算 FC 运行 Gitea 应用服务，降低计算层运维成本。
- 通过 FC HTTP 触发器内网地址向同 VPC 内其他 FC 函数提供服务，不绑定公网域名。
- 使用 NAS 持久化存储 Git 仓库、配置和运行数据，避免数据依赖 FC 实例本地磁盘。
- 使用 RDS PostgreSQL 保存 Gitea 元数据。
- 使用 OSS 保存适合对象存储的文件，并支持跨地域 Git 数据中转。
- 保留与 GitHub 的仓库同步能力，降低国内访问 GitHub 不稳定的影响。
- 为后续 Gitea Actions CI 执行环境预留扩展能力。

本方案不引入 Agent Sandbox、Pi Agent、AgenticFS 等 Agent 基础设施。

## 2. 总体架构

```text
                同 VPC 的其他 FC 函数
                           |
                           | HTTPS（FC 内网触发器地址）
                           |
                 +-------------------+
                 | FC HTTP 触发器     |
                 | 仅内网 URL         |
                 +-------------------+
                           |
                           |
                 +-------------------+
                 | FC 函数           |
                 | Gitea 自定义容器  |
                 +-------------------+
                       |       |
             Git 仓库  |       | 元数据
                       |       |
                 +---------+ +----------------+
                 |   NAS   | | RDS PostgreSQL |
                 | NFS     | |                |
                 +---------+ +----------------+
                       |
                       |
                 +-------------+
                 |     OSS     |
                 | LFS/附件/备份 |
                 +-------------+

                   GitHub 同步
                       |
                 +----------------+
                 | Git Relay      |
                 | 海外 FC 函数    |
                 +----------------+
                       |
                       | 异步文件中转
                       |
                 +-------------+
                 |     OSS     |
                 +-------------+
```

## 3. 阿里云资源规划

### 3.1 FC：Gitea 应用服务

使用阿里云函数计算 FC，以自定义容器方式运行 Gitea。

初始建议：

- 部署形态：FC 自定义容器。
- 实例规格：1 vCPU、1 GiB 内存起步，按压力测试结果调整。
- 容器镜像：固定版本的 Gitea 镜像，存放在 ACR。
- 网络：VPC 私有网络，与 NAS、RDS 位于同一 VPC。
- 访问入口：FC HTTP 触发器仅保留内网 URL，供同 VPC 内其他 FC 函数访问；关闭公网 URL，不绑定自定义域名。
- 实例策略：最大实例数限制为 1，不配置预留实例，按请求启动、空闲后释放。

上述配置优先保证单实例下的数据持久化与内网访问边界，FC 具体承担的职责如下：

FC 负责：

- 向同 VPC 内其他 FC 函数提供 Gitea Web、API 和 Git over HTTP/HTTPS 服务。
- Gitea 后台任务。
- 与 RDS、NAS、OSS 的连接。

FC 运行形态需要关注以下限制：

- 实例本地磁盘不持久，配置、运行数据和仓库必须存放在 NAS、RDS 或 OSS。
- 实例可能被冻结或回收，不配置预留实例，需验证 Gitea 队列和后台任务在回收后能正常恢复。
- HTTP 触发器不提供原生 TCP/SSH 入口，Git SSH 需要独立 TCP 网关，或仅使用 HTTPS。

初期采用单实例部署，最大实例数限制为 1，避免多实例同时操作仓库带来的文件锁和一致性问题。

### 3.2 NAS：Git 仓库存储

使用阿里云 NAS，通过 NFS 挂载到 FC 函数实例。

建议初期选择通用型 NAS，具体性能规格根据仓库规模和并发访问量评估。

挂载目录：

```text
/mnt/gitea/
└── qtcloud-gitea-prod/
    ├── data/
    │   └── conf/
    └── repositories/
        ├── organization-a/
        │   ├── project-a.git/
        │   └── project-b.git/
        └── organization-b/
            └── project-c.git/
```

Gitea 配置：

```ini
[repository]
ROOT = /mnt/gitea/qtcloud-gitea-prod/repositories
```

FC 函数将平台共享 NAS 挂载到 `/mnt/gitea`，Gitea 使用独占目录 `/mnt/gitea/qtcloud-gitea-prod`，配置、运行数据和仓库均落在此目录，避免实例重建后丢失数据。

关键要求：

- 优先评估 NFSv4.0。
- 确认文件锁、原子重命名和目录操作符合 Git 的使用要求。
- 确保 FC 函数运行用户具有正确的读写权限。
- NAS 挂载必须配置为可靠的启动依赖，避免 NAS 未挂载时 Gitea 向本地空目录写入数据。
- 对 NAS 吞吐、IOPS、延迟和并发访问进行压力测试。
- 验证 FC 实例冷启动、冻结和回收重建后 NAS 挂载自动恢复。

NAS 是在线 Git 仓库的权威存储，不使用 OSSFS 将 OSS Bucket 直接挂载为 Git 仓库目录。

### 3.3 RDS PostgreSQL：数据库

使用阿里云 RDS PostgreSQL。

初期建议：

- 数据库：PostgreSQL。
- 部署形态：主备高可用。
- 网络：与 Gitea FC 函数位于同一 VPC。
- 访问方式：私网地址。
- 备份：启用自动备份。
- 数据库名称：qtcloud_gitea。

Gitea 数据库保存：

- 用户和组织。
- 仓库元数据。
- Issue、Pull Request。
- 权限和协作信息。
- Web Hook 和其他系统配置。

Git 仓库对象仍然保存在 NAS 中，而不是 PostgreSQL。

### 3.4 OSS：对象存储

OSS 不作为 Git Bare Repository 的在线存储。

主要用途：

- Git 仓库存放在 NAS。
- Gitea 元数据存放在 RDS PostgreSQL。
- Git LFS 文件和附件存放在 OSS（按 Gitea 版本和配置验证）。
- 备份文件、Git Bundle 中转文件和 CI 构建产物存放在 OSS。

OSS 同时作为 Git Relay 的异步文件中转介质。

Gitea 数据桶使用 `qtcloud-gitea-data`，按 `lfs/`、`attachments/`、`backups/`、`bundles/`、`ci/` 前缀组织对象。

## 4. Gitea 部署

### 4.1 FC 自定义容器

Gitea 以自定义容器镜像部署为 FC 函数。基础设施代码位于 `manifests/terraform/`，应用级资源统一使用 `qtcloud-gitea-prod` 前缀。

部署步骤：

1. 构建或拉取固定版本的 Gitea 镜像，推送到 ACR。
2. 创建 FC 自定义容器函数，指定镜像和 3000 端口。
3. 配置 VPC、安全组和 NAS 挂载点，映射配置、运行数据和仓库目录。
4. 通过环境变量或 NAS 中的配置文件注入数据库连接、内网访问地址、邮件服务等配置。
5. 设置最大实例数为 1，不配置预留实例，配置健康检查和 HTTP 触发器。
6. 关闭 HTTP 触发器公网 URL，仅保留内网地址，并将 Gitea 的 `DOMAIN`、`ROOT_URL` 与该内网地址对齐。

生产部署时应固定经过验证的 Gitea 镜像版本，不建议长期使用浮动的 `stable` 标签。

数据库连接、内网访问地址、邮件服务等配置写入 Gitea 配置文件或 FC 环境变量。FC 函数、触发器和挂载配置应纳入版本管理，便于重建。

### 4.2 内网入口

Gitea 不绑定自定义域名，仅使用 FC HTTP 触发器的内网地址：

```text
https://<FC HTTP 触发器内网域名>
```

该地址形如 `https://<函数域名>.cn-hangzhou-vpc.fcapp.run`，由 FC 生成，可通过 `terraform output fc_http_intranet_url` 获取。

- FC HTTP 触发器关闭公网 URL（`disableURLInternet=true`）。
- 只有与 Gitea FC 位于同一 VPC 的其他 FC 函数可以访问该内网地址。
- Gitea 的 `DOMAIN` 和 `ROOT_URL` 必须与该内网地址保持一致，以便克隆地址和回调地址正确。
- 不配置公网 DNS、TLS 证书和自定义域名绑定，不触发 FC 自定义域名的阿里云 ICP 备案校验。

`qtcloud-pi` 服务沙箱与 Gitea FC 同属平台 VPC 网络时，访问方式与调用 `qtcloud-pi` 私网地址一致：直接将该内网触发器地址作为基址使用（`terraform output -raw fc_http_intranet_url`），无需额外流量令牌。`qtcloud-pi` 通过 `GITEA_BASE_URL` / `GITEA_TOKEN` 接收配置并透传给 Pi 进程。

FC HTTP 触发器不提供原生 TCP/SSH 入口，Git SSH 暂不直接由 FC 提供。如必须保留 SSH 方式，需要部署独立 TCP 网关转发到 Gitea SSH 服务并单独验证；否则 Git 操作统一使用 HTTPS。

### 4.3 机器/API 接入

`qtcloud-auth` 尚未提供 OAuth2 授权码与 OIDC 端点，Gitea 暂不接入统一登录；`qtcloud-pi` 等调用方通过 Gitea 本地机器账号与 PAT 访问 API/Git：

- 机器账号使用普通 Gitea 用户（当前约定账号名 `qtcloud`），由管理员在 Gitea 内创建，不授予管理员权限。
- 令牌通过 `POST /api/v1/users/{username}/tokens` 签发，调用时携带 `Authorization: token <PAT>` 或 `Authorization: Bearer <PAT>`。
- 访问基址为 FC 内网触发器地址（`terraform output -raw fc_http_intranet_url`），调用方须与 Gitea FC 同 VPC；当前配置由 `qtcloud-pi` 持有。
- 机器账号口令与 PAT 属于运行时密钥，不写入仓库或 Terraform 状态，由调用方的密钥管理保存。
- Gitea 管理员账号与机器账号凭据由运维另行保管，不随部署产物分发。

安全要求：

- RDS 不开放公网访问。
- NAS 仅允许指定 VPC 内的 FC 函数访问。
- Gitea 不直接暴露公网管理端口。
- FC HTTP 触发器关闭公网 URL，仅保留内网入口。
- 其他 FC 函数必须位于同一 VPC，并通过 FC 内网触发器地址访问 Gitea。
- FC 通过 VPC 和安全组限制访问来源。

## 5. GitHub 同步

国内 Gitea 与 GitHub 之间通过独立的 Git Relay 服务同步。

不采用国内 FC 函数直接访问 GitHub 的方式作为唯一同步路径。

### 5.1 同步方向

| 仓库类型 | 权威源 | 同步方向 |
|---|---|---|
| 量潮自有项目 | 国内 Gitea | Gitea → GitHub |
| 外部开源项目 | GitHub | GitHub → Gitea |

同一个仓库只能有一个权威写入源，避免双向独立写入产生冲突。

### 5.2 Git Relay

Git Relay 是独立的 Git 同步服务，不与 Gitea 主服务耦合。

建议部署在海外区域的 FC 函数，负责：

1. 从 GitHub 获取仓库更新。
2. 生成 Git Bundle 或其他可验证的同步包。
3. 上传同步包到 OSS。
4. 国内同步端（同 VPC 内的 FC 函数）从 OSS 下载同步包。
5. 通过 FC 内网地址将更新导入国内 Gitea。
6. 记录同步状态和失败原因。

反向同步则由国内同步端生成同步包，海外 FC 函数获取后推送到 GitHub。

### 5.3 OSS 中转可靠性验证

OSS 中转并不意味着自动解决跨境网络问题。

需要单独验证：

- 海外 FC 函数到 OSS 的上传成功率。
- 国内 FC 函数到 OSS 的下载成功率。
- 跨地域 OSS 访问的实际网络路径。
- 大文件上传、断点续传和重试能力。
- 同步延迟、吞吐和成本。

同步包应包含仓库标识、目标分支或引用、生成时间、校验值和唯一任务 ID。

同步服务必须具备重试、幂等和失败恢复能力。

## 6. 备份与恢复

至少建立三类备份：

- PostgreSQL：RDS 自动备份 + 定期逻辑备份。
- NAS 仓库：NAS 快照 + 定期 OSS 归档。
- Gitea 配置：NAS 配置文件定期备份到 OSS。

备份需要满足：

- 数据库与仓库数据能够对应到同一恢复时间点。
- 备份文件具有校验值。
- 备份任务有成功或失败记录。
- 定期执行完整恢复演练。

恢复顺序：

1. 恢复 NAS 仓库数据。
2. 恢复 PostgreSQL。
3. 恢复 Gitea 配置。
4. 部署或启动 FC 函数。
5. 验证仓库、用户、权限和协作数据。

## 7. Gitea Actions

Gitea Actions 作为后续独立的 CI 能力建设。

需要区分：

- Gitea：负责工作流管理和任务调度。
- Runner：负责领取任务和执行 Job。
- 执行环境：负责提供 Job 所需的隔离运行环境。

初期不要求部署 Actions Runner。

后续可以独立评估 Runner 的部署方式，例如同 VPC 内的容器实例或按需创建的任务执行环境，不复用 Gitea FC 函数实例；Runner 需能访问 Gitea 的 FC HTTP 触发器内网地址。

CI 执行目录应独立于 Gitea 在线仓库目录。Runner 通过 Git 协议获取代码，执行完成后再通过 Git 协议提交或推送结果，不直接修改 Gitea 的 NAS 仓库目录。

## 8. 实施阶段

### 阶段一：基础设施

- 创建 VPC 和安全组。
- 创建 NAS 并完成 NFS 挂载配置。
- 创建 RDS PostgreSQL。
- 创建 OSS Bucket。
- 创建 ACR 仓库并准备 FC 部署权限。
- 验证 FC 到 NAS、RDS、OSS 的连通性。

### 阶段二：部署 Gitea

- 构建或同步固定版本的 Gitea 镜像到 ACR。
- 创建 FC 自定义容器函数。
- 配置 Gitea 数据目录和 NAS 仓库目录。
- 配置 PostgreSQL。
- 配置 FC 内网触发器并关闭公网 URL，将 Gitea 的 `DOMAIN`、`ROOT_URL` 对齐内网触发器地址。
- 确认 FC 不配置预留实例并设置最大实例数为 1。
- 创建管理员账号和组织。

### 阶段三：验证

重点验证：

- 仓库创建、Clone、Fetch、Push。
- 大仓库 Clone 和 Push。
- 多用户并发操作。
- NAS 文件锁和权限。
- FC 冷启动、实例冻结和回收后的自动恢复。
- FC 后台任务和队列执行。
- RDS 备份和恢复。
- NAS 备份和恢复。

### 阶段四：GitHub 同步

- 部署海外 Git Relay（FC 函数）。
- 实现 Git Bundle 生成和导入。
- 接入 OSS 中转。
- 验证跨境上传和下载。
- 实现同步任务状态管理、重试和日志。

### 阶段五：CI 扩展

- 启用 Gitea Actions。
- 部署独立 Runner。
- 验证任务隔离和执行权限。
- 根据任务规模评估弹性执行能力。

## 9. 验收标准

- 内网访问：同 VPC 内其他 FC 函数可以通过 FC 内网 HTTPS 地址访问 Gitea。
- qtcloud 内网接入：`qtcloud-pi` 可通过 Gitea 内网触发器访问（`/api/healthz` 返回 `status: pass`），配置由 `GITEA_BASE_URL` / `GITEA_TOKEN` 注入。
- 机器/API 接入：`qtcloud` 机器账号使用 Gitea PAT 可以访问 Gitea API 与 Git over HTTPS，凭据不进入仓库或 Terraform 状态。
- 公网入口：FC HTTP 触发器公网 URL 已关闭，不绑定自定义域名。
- Git HTTP：同 VPC 内 FC 通过内网地址完成 Clone、Fetch、Push。
- Git SSH：FC 不直接提供 SSH；如通过独立 TCP 网关接入，SSH Clone 和 Push 正常。
- 数据库：Gitea 元数据正常持久化。
- 仓库存储：仓库数据实际存储在 NAS。
- 文件系统：Git 并发操作及锁机制正常。
- 服务恢复：FC 实例冷启动、冻结或回收后 Gitea 自动恢复。
- 后台任务：队列、Web Hook 和镜像同步任务正常执行。
- 数据备份：数据库和仓库均可恢复。
- GitHub 同步：可以完成双向指定方向的同步。
- 网络可靠性：OSS 中转链路通过实际测试。

## 10. 最终架构决议

量潮自托管 Gitea 采用以下架构：

- 计算层：阿里云函数计算 FC + 自定义容器。
- 仓库存储层：阿里云 NAS，通过 NFS 挂载。
- 数据库层：阿里云 RDS PostgreSQL。
- 对象存储层：阿里云 OSS。
- 访问层：跨网络调用方经标准网关 `https://api.quanttide.com/qtcloud-gitea` 访问，网关指向适配层 provider，由适配层在 VPC 内回源；Gitea 引擎与 FC 触发器不直接对公网开放，VPC 内其他 FC 仍可走内网地址。SSH 如需要经独立 TCP 网关接入。〔2026-12-28 修订，取代原「仅内网触发器」口径，详见文首修订说明〕
- 同步层：独立 Git Relay（海外 FC 函数）+ OSS 异步中转。
- CI 层：后续独立建设 Gitea Actions Runner。

初期采用单 Gitea FC 函数，最大实例数限制为 1，不引入复杂的多实例集群。

这套架构将 Gitea 应用、Git 仓库、数据库和对象存储分离，并仅通过 FC 内网触发器对同 VPC 内其他 FC 函数提供服务，既能控制初期部署复杂度，也为后续扩容、备份和 CI 建设保留空间。
