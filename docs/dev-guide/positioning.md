# qtcloud-gitea 全局定位（平台适配器口径）

状态：**定位定义（2026-12-28 拍板）**。本文回答 `qtcloud-gitea` 是什么、不是什么；业务角色的领域定义在 qtcloud-devops 的[研发治理三角](https://github.com/quanttide/qtcloud-devops/blob/main/docs/dev-guide/governance-triangle.md)。

## 1. 定位

`qtcloud-gitea` 是自托管 **Gitea 平台的适配器**：把 Gitea 原生的账号、组织、仓库、Git 传输、Webhook、分支保护、Token、Actions、部署与网关接入等能力，按量潮云服务惯例重组为可被上层（含 qtcloud-devops）编排复用的平台服务。

它为**闭源内部加工**提供所需的平台机制：私有工作区、force-push 与历史重写所需的分支保护例外、原始事件透传、以及通往 GitHub 的发布中继的平台侧一半。

## 2. 它不是什么

- **不是「提案箱」语义的所有者**：提案箱是 qtcloud-devops 领域层对 Gitea 这一载体的业务定义；提案状态机、阶段、闸门、裁决与清洗规则不归本适配器。
- **不是第二个 DevOps 系统**：不内置 `(repo, scope, version)` 版本账本、发布状态机或交付证据模型。
- **不是 Gitea 的 Fork/重写**：上游引擎一行不改，钉稳定 release；适配层是独立的薄服务/边车，CLI 是官方 `gt` 的薄外壳。
- **不做双向对等同步**：Gitea → GitHub 的单向发布通道由上层裁决；GitHub → Gitea 仅用于外部开源依赖镜像。

判别测试：同一个 Gitea 平台明天被编排成另一种业务角色时，本适配器的代码与平台命令不需要修改，需要修改的是领域编排。

## 3. 职责边界

| 归 qtcloud-gitea 适配器 | 归 qtcloud-devops 领域层 |
|---|---|
| Gitea 用户/机器账号、PAT 与凭据托管的平台机制 | 机器账号在治理流程中的角色与授权策略 |
| org/repo/webhook/分支保护/保护例外的 API 编排 | 何时建仓、提案归属哪个 scope/version |
| Git HTTP/SSH 传输、LFS、中继同步任务与状态 | 同步方向的权威源规则、开源清洗与定稿裁决 |
| 原始 webhook 事件透传与适配层网关回源 | 事件 → 提案/版本事件的语义归一化与状态流转 |
| `gt` 外壳 CLI：`auth`、`repo provision/clone`、`relay`、`doctor`、平台管理面 | `propose/track/submit` 等流程命令与闸门 |
| Gitea 容器、NAS/RDS/OSS、网关登记与部署 | 研发治理方法论、版本规范、账本契约 |

## 4. 与开闭战略的关系

量潮基本战略之一是**「开打闭」**：开源事实与结果（定稿后进入 GitHub），闭源认知与过程（在 Gitea 内部加工，允许 force push 重写历史清除过程痕迹，再单向开源）。

适配器只提供该战略在 Gitea 侧所需的**机制**：

- 私有实例与注册关闭，保证加工过程不公开；
- 受控的 force-push / 分支保护例外，使历史重写可执行且可审计；
- webhook 与 API 让上层能感知加工与定稿信号；
- 中继与 Git 传输能力支撑清洗后历史向 GitHub 的单向发布。

**「清洗什么、何时允许开源、发布什么」由 devops 领域流程和人决定**，适配器不内置这些判断。

## 5. 访问形态

- 跨网络调用方（CLI、lite/studio、agent）统一经标准网关：`https://api.quanttide.com/qtcloud-gitea`，网关指向本适配器 provider，由适配层在 VPC 内回源 Gitea。
- Gitea 引擎与 FC/常驻实例触发器不直接对公网开放；VPC 内其他服务可走内网地址。
- 网关只挂适配层一个后端，Gitea 全量路由（页面/API/Git HTTP/静态资源）的路径改写与流式透传由适配层负责，不在网关逐条登记。

详见 [CLI 开发者指南](cli.md) 与 [Gitea 部署方案](index.md)。

## 6. 现状与未决

- 已有：上游镜像 + entrypoint、FC/RDS/OSS Terraform、provider 发布流水线、网关决议与 CLI 设计文档。
- 未有：`src/provider` 适配层代码、`src/cli` 代码、lite/studio/site。
- 未决：引擎计算形态（FC 缩容 + NAS 的冻结恢复风险 vs 常驻容器）待实测；身份云就绪前以 PAT 过渡。
