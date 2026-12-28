# CHANGELOG

## [Unreleased]

- 修订存储拓扑命名：确立环境资源物理隔离规范，NAS 采用方案 A——一环境一独占 NAS（`qtcloud-gitea-prod`），容器挂载点固定 `/mnt/qtcloud-gitea`（去掉 `/mnt/gitea/qtcloud-gitea` 重复两层），其下直接 `repositories/`、`data/`；OSS 桶按环境命名 `qtcloud-gitea-data-prod`；标注当前 Terraform 仍引用平台共享 NAS 与旧桶名，改造留下一轮
- 新增开发者文档 `docs/dev-guide/positioning.md`：平台适配器定位（领域角色归 qtcloud-devops，不下沉适配器）
- 新增开发者文档 `docs/dev-guide/cli.md`：定义 CLI 端位 `qtcloud-gitea`（crate `qtcloud-gitea-cli`）作为官方 `gt` 的量潮外壳，明确身份桥、命令面、配置与首版验收判据
- 架构决议：跨网络调用统一走标准网关 `https://api.quanttide.com/qtcloud-gitea`（网关统一鉴权 + 适配层 VPC 回源），取代原「FC 仅内网触发器」访问模型；`docs/dev-guide/index.md` 文首与最终决议同步修订，引擎 FC/常驻容器形态保留为待实测项
- 取消 FC 预留实例并将函数规格从 2 vCPU / 4 GiB 降为 1 vCPU / 1 GiB，避免按量实例常驻计费
- 补充机器/API 接入说明：使用 Gitea 本地机器账号与 PAT，替代尚未实现的 qtcloud-auth OIDC 登录

## [0.1.0] - 2026-12-18

- 初始化应用仓库：README、CHANGELOG、LICENSE（Apache-2.0）
- 添加 Gitea 阿里云部署方案，计算层使用 FC 自定义容器
- 添加应用级 Terraform：FC 函数、HTTP 内网触发器、预留实例、RDS、OSS 与 NAS 挂载
- 添加 Gitea 容器镜像与 provider 部署流水线
- 取消自定义域名，同 VPC 内其他 FC 及 qtcloud provider 通过 FC 内网触发器访问 Gitea
