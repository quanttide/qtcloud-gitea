# CHANGELOG

## [Unreleased]

- 新增开发者文档 `docs/dev-guide/positioning.md`：平台适配器定位（领域角色归 qtcloud-devops，不下沉适配器）
- 新增开发者文档 `docs/dev-guide/cli.md`：定义 CLI 端位 `qtcloud-gitea`（crate `qtcloud-gitea-cli`）作为官方 `gt` 的量潮外壳，明确身份桥、命令面、配置与首版验收判据
- 架构决议：跨网络调用统一走标准网关 `https://api.quanttide.com/qtcloud-gitea`（网关统一鉴权 + 适配层 VPC 回源），取代原「FC 仅内网触发器」访问模型；`docs/dev-guide/index.md` 文首与最终决议同步修订，引擎 FC/常驻容器形态保留为待实测项
- 补充机器/API 接入说明：使用 Gitea 本地机器账号与 PAT，替代尚未实现的 qtcloud-auth OIDC 登录

## [0.1.1] - 2026-12-28

### Fixed

- 修复 entrypoint 在独占 NAS 挂载根目录执行 `chown` 被 NFS 拒绝（`Operation not permitted`）导致容器退出（CAExited）：chown 失败改为告警不阻断，FC 已按 `USER_UID/USER_GID` 挂载，属主正确

### Changed

- 存储拓扑落地：新增 qtcloud-gitea 环境独占 NAS（`alicloud_nas_file_system` + VPC 访问组/规则 + 挂载点），FC 挂载点由 `/mnt/gitea/qtcloud-gitea-prod` 收敛为 `/mnt/qtcloud-gitea`，其下直接 `repositories/`、`data/`
- 明确数据库隔离口径：一环境一个 RDS 实例，同环境服务共享实例但用独立 database + 最小权限账号；沿用平台 prod RDS 上的独立库 `qtcloud_gitea` 与 DBOwner 账号
- 触发器在网关适配层上线前临时开放公网 URL 供部署验收，并新增 `INSTALL_LOCK=true`、`DISABLE_REGISTRATION=true` 环境变量
- 取消 FC 预留实例并将函数规格从 2 vCPU / 4 GiB 降为 1 vCPU / 1 GiB，避免按量实例常驻计费

## [0.1.0] - 2026-12-18

- 初始化应用仓库：README、CHANGELOG、LICENSE（Apache-2.0）
- 添加 Gitea 阿里云部署方案，计算层使用 FC 自定义容器
- 添加应用级 Terraform：FC 函数、HTTP 内网触发器、预留实例、RDS、OSS 与 NAS 挂载
- 添加 Gitea 容器镜像与 provider 部署流水线
- 取消自定义域名，同 VPC 内其他 FC 及 qtcloud provider 通过 FC 内网触发器访问 Gitea
