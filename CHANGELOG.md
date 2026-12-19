# CHANGELOG

## [Unreleased]

- 取消 FC 预留实例并将函数规格从 2 vCPU / 4 GiB 降为 1 vCPU / 1 GiB，避免按量实例常驻计费
- 补充机器/API 接入说明：使用 Gitea 本地机器账号与 PAT，替代尚未实现的 qtcloud-auth OIDC 登录

## [0.1.0] - 2026-12-18

- 初始化应用仓库：README、CHANGELOG、LICENSE（Apache-2.0）
- 添加 Gitea 阿里云部署方案，计算层使用 FC 自定义容器
- 添加应用级 Terraform：FC 函数、HTTP 内网触发器、预留实例、RDS、OSS 与 NAS 挂载
- 添加 Gitea 容器镜像与 provider 部署流水线
- 取消自定义域名，同 VPC 内其他 FC 及 qtcloud provider 通过 FC 内网触发器访问 Gitea
