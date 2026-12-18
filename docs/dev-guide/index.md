# Gitea 阿里云部署方案

## 1. 建设目标

在阿里云部署自托管 Gitea，为量潮内部项目提供稳定、可控的 Git 仓库服务。

建设目标：

- 在国内提供稳定的 Git 仓库访问和代码协作服务。
- 使用 NAS 持久化存储 Git 仓库，避免仓库数据依赖 ECS 本地磁盘。
- 使用 RDS PostgreSQL 保存 Gitea 元数据。
- 使用 OSS 保存适合对象存储的文件，并支持跨地域 Git 数据中转。
- 保留与 GitHub 的仓库同步能力，降低国内访问 GitHub 不稳定的影响。
- 为后续 Gitea Actions CI 执行环境预留扩展能力。

本方案不引入 Agent Sandbox、Pi Agent、AgenticFS 等 Agent 基础设施。

## 2. 总体架构

```text
                         开发者
                           |
                           | HTTPS / SSH
                           |
                    +-------------+
                    |  SLB / ALB  |
                    +-------------+
                           |
                           |
                    +-------------+
                    | Gitea ECS   |
                    | Docker      |
                    +-------------+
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
                 +-------------+
                 | Git Relay   |
                 | 海外节点     |
                 +-------------+
                       |
                       | 异步文件中转
                       |
                 +-------------+
                 |     OSS     |
                 +-------------+
```

## 3. 阿里云资源规划

### 3.1 ECS：Gitea 应用服务

部署一台 ECS，使用 Docker Compose 运行 Gitea。

初始建议：

- 实例数量：1 台。
- 操作系统：Alibaba Cloud Linux / Ubuntu LTS。
- CPU：2 vCPU。
- 内存：4 GiB。
- 系统盘：40–100 GiB ESSD。
- 部署方式：Docker Compose。
- 网络：VPC 私有网络。
- 公网入口：ALB 或 SLB。

ECS 负责：

- Gitea Web 服务。
- Git over HTTP/HTTPS。
- Git SSH 服务。
- Gitea 后台任务。
- 与 RDS、NAS、OSS 的连接。

初期采用单实例部署，避免多实例同时操作仓库带来的文件锁和一致性问题。

### 3.2 NAS：Git 仓库存储

使用阿里云 NAS，通过 NFS 挂载到 Gitea ECS。

建议初期选择通用型 NAS，具体性能规格根据仓库规模和并发访问量评估。

挂载目录：

```text
/mnt/gitea/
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
ROOT = /data/git/repositories
```

Docker 容器将 NAS 挂载目录映射到 `/data/git/repositories`。

关键要求：

- 优先评估 NFSv4.0。
- 确认文件锁、原子重命名和目录操作符合 Git 的使用要求。
- 确保 Gitea 容器运行用户具有正确的读写权限。
- NAS 挂载必须配置为可靠的启动依赖，避免 NAS 未挂载时 Gitea 向本地空目录写入数据。
- 对 NAS 吞吐、IOPS、延迟和并发访问进行压力测试。

NAS 是在线 Git 仓库的权威存储，不使用 OSSFS 将 OSS Bucket 直接挂载为 Git 仓库目录。

### 3.3 RDS PostgreSQL：数据库

使用阿里云 RDS PostgreSQL。

初期建议：

- 数据库：PostgreSQL。
- 部署形态：主备高可用。
- 网络：与 Gitea ECS 位于同一 VPC。
- 访问方式：私网地址。
- 备份：启用自动备份。
- 数据库名称：gitea。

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

## 4. Gitea 部署

### 4.1 Docker Compose

在 ECS 上创建部署目录：

```text
/opt/gitea/
├── compose.yaml
├── config/
└── data/
```

其中：

- `config/` 保存 Gitea 配置。
- `data/` 保存非仓库类运行数据。
- NAS 挂载到容器的仓库目录。

示例配置：

```yaml
services:
  gitea:
    image: gitea/gitea:stable
    container_name: gitea
    restart: always

    environment:
      USER_UID: 1000
      USER_GID: 1000

    ports:
      - "3000:3000"
      - "2222:22"

    volumes:
      - ./data:/data
      - /mnt/gitea/repositories:/data/git/repositories

    depends_on: []
```

生产部署时应固定经过验证的 Gitea 镜像版本，不建议长期使用浮动的 `stable` 标签。

数据库连接、域名、SSH 端口、邮件服务等配置写入 Gitea 配置文件或环境变量。

### 4.2 网络入口

建议使用：

```text
https://git.quanttide.com
```

HTTPS 流量通过 ALB/SLB 转发至 ECS 的 Gitea Web 服务。

Git SSH 使用独立端口，例如：

```text
ssh://git@git.quanttide.com:2222/organization/repository.git
```

安全要求：

- RDS 不开放公网访问。
- NAS 仅允许指定 VPC 内的 ECS 访问。
- Gitea 管理端口不直接暴露公网。
- SSH 仅开放必要端口。
- HTTPS 配置有效 TLS 证书。
- ECS 使用安全组限制访问来源。

## 5. GitHub 同步

国内 Gitea 与 GitHub 之间通过独立的 Git Relay 服务同步。

不采用国内 ECS 直接访问 GitHub 的方式作为唯一同步路径。

### 5.1 同步方向

| 仓库类型 | 权威源 | 同步方向 |
|---|---|---|
| 量潮自有项目 | 国内 Gitea | Gitea → GitHub |
| 外部开源项目 | GitHub | GitHub → Gitea |

同一个仓库只能有一个权威写入源，避免双向独立写入产生冲突。

### 5.2 Git Relay

Git Relay 是独立的 Git 同步服务，不与 Gitea 主服务耦合。

建议部署在海外 ECS，负责：

1. 从 GitHub 获取仓库更新。
2. 生成 Git Bundle 或其他可验证的同步包。
3. 上传同步包到 OSS。
4. 国内同步端从 OSS 下载同步包。
5. 将更新导入国内 Gitea。
6. 记录同步状态和失败原因。

反向同步则由国内同步端生成同步包，海外节点获取后推送到 GitHub。

### 5.3 OSS 中转可靠性验证

OSS 中转并不意味着自动解决跨境网络问题。

需要单独验证：

- 海外 ECS 到 OSS 的上传成功率。
- 国内 ECS 到 OSS 的下载成功率。
- 跨地域 OSS 访问的实际网络路径。
- 大文件上传、断点续传和重试能力。
- 同步延迟、吞吐和成本。

同步包应包含仓库标识、目标分支或引用、生成时间、校验值和唯一任务 ID。

同步服务必须具备重试、幂等和失败恢复能力。

## 6. 备份与恢复

至少建立三类备份：

- PostgreSQL：RDS 自动备份 + 定期逻辑备份。
- NAS 仓库：NAS 快照 + 定期 OSS 归档。
- Gitea 配置：配置文件定期备份到 OSS。

备份需要满足：

- 数据库与仓库数据能够对应到同一恢复时间点。
- 备份文件具有校验值。
- 备份任务有成功或失败记录。
- 定期执行完整恢复演练。

恢复顺序：

1. 恢复 NAS 仓库数据。
2. 恢复 PostgreSQL。
3. 恢复 Gitea 配置。
4. 启动 Gitea。
5. 验证仓库、用户、权限和协作数据。

## 7. Gitea Actions

Gitea Actions 作为后续独立的 CI 能力建设。

需要区分：

- Gitea：负责工作流管理和任务调度。
- Runner：负责领取任务和执行 Job。
- 执行环境：负责提供 Job 所需的隔离运行环境。

初期不要求部署 Actions Runner。

后续可以独立评估 Runner 的部署方式，例如 ECS 常驻 Runner 或按需创建的任务执行环境。

CI 执行目录应独立于 Gitea 在线仓库目录。Runner 通过 Git 协议获取代码，执行完成后再通过 Git 协议提交或推送结果，不直接修改 Gitea 的 NAS 仓库目录。

## 8. 实施阶段

### 阶段一：基础设施

- 创建 VPC 和安全组。
- 创建 ECS。
- 创建 NAS 并完成 NFS 挂载。
- 创建 RDS PostgreSQL。
- 创建 OSS Bucket。
- 验证 ECS 到 NAS、RDS、OSS 的连通性。

### 阶段二：部署 Gitea

- 部署 Docker 和 Docker Compose。
- 配置 Gitea 数据目录。
- 配置 PostgreSQL。
- 配置 NAS 仓库目录。
- 配置域名、HTTPS 和 SSH。
- 创建管理员账号和组织。

### 阶段三：验证

重点验证：

- 仓库创建、Clone、Fetch、Push。
- 大仓库 Clone 和 Push。
- 多用户并发操作。
- NAS 文件锁和权限。
- ECS 重启后的自动恢复。
- RDS 备份和恢复。
- NAS 备份和恢复。

### 阶段四：GitHub 同步

- 部署海外 Git Relay。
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

- Web 服务：可以通过 HTTPS 正常访问。
- Git HTTP：Clone、Fetch、Push 正常。
- Git SSH：SSH Clone、Push 正常。
- 数据库：Gitea 元数据正常持久化。
- 仓库存储：仓库数据实际存储在 NAS。
- 文件系统：Git 并发操作及锁机制正常。
- 服务恢复：ECS 重启后 Gitea 自动恢复。
- 数据备份：数据库和仓库均可恢复。
- GitHub 同步：可以完成双向指定方向的同步。
- 网络可靠性：OSS 中转链路通过实际测试。

## 10. 最终架构决议

量潮自托管 Gitea 采用以下架构：

- 计算层：阿里云 ECS + Docker Compose。
- 仓库存储层：阿里云 NAS，通过 NFS 挂载。
- 数据库层：阿里云 RDS PostgreSQL。
- 对象存储层：阿里云 OSS。
- 访问层：域名 + HTTPS + SSH。
- 同步层：独立 Git Relay + OSS 异步中转。
- CI 层：后续独立建设 Gitea Actions Runner。

初期采用单 Gitea ECS 实例，不引入复杂的多实例集群。

这套架构将 Gitea 应用、Git 仓库、数据库和对象存储分离，既能控制初期部署复杂度，也为后续扩容、备份和 CI 建设保留空间。
