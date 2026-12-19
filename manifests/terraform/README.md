# qtcloud-gitea IaC（应用级）

qtcloud-gitea 的应用级 Terraform 配置，在阿里云杭州地域部署自托管 Gitea。

## 范围

本目录管理应用级资源：

- FC 3.0 函数 `qtcloud-gitea-prod`、HTTP 触发器和 FC 默认角色 `qtcloud-gitea-prod-fc`（默认不配置预留实例）。
- Gitea 数据桶 `qtcloud-gitea-data` 及其 FC 角色访问策略。
- 共享 RDS 上的数据库 `qtcloud_gitea` 与账号 `qtcloud_gitea`。

系统级共享资源由 quanttide-platform 管理，本目录通过 `terraform_remote_state` 引用：VPC、交换机 `cn-hangzhou-k`、安全组、RDS 实例、NAS 文件系统与 k、h 两可用区挂载点。

Gitea 不绑定自定义域名，不配置 DNS 和 TLS 证书。FC HTTP 触发器关闭公网 URL，只保留同 VPC 内其他 FC 函数使用的内网触发器地址。

## 资源与命名

- RDS 数据库：`qtcloud_gitea`，创建在共享 RDS 实例上，账号 `qtcloud_gitea`，权限 `DBOwner`。
- OSS 桶：`qtcloud-gitea-data`，私有、版本控制、SSE-OSS，对象前缀为 `lfs/`、`attachments/`、`backups/`、`bundles/`、`ci/`。
- FC 函数：`qtcloud-gitea-prod`，自定义容器，端口 3000，1 vCPU、1 GiB 内存起步。
- FC HTTP 触发器：关闭公网 URL，仅保留内网地址；同 VPC 内其他 FC 函数通过该地址访问 Gitea。
- FC 默认角色：`qtcloud-gitea-prod-fc`，授予 VPC 网卡管理权限和数据桶最小读写权限。
- Terraform state：`qtcloud-gitea/terraform.tfstate`，存放在 `quanttide-terraform-state` 桶。

NAS 使用平台共享文件系统 `quanttide-prod` 的 `cn-hangzhou-k` 挂载点，FC 容器内挂载到 `/mnt/gitea`。Gitea 使用独占目录 `/mnt/gitea/qtcloud-gitea-prod`：

```text
/mnt/gitea/qtcloud-gitea-prod/
├── data/
│   └── conf/
└── repositories/
```

FC 通过 Gitea 环境变量注入数据库、内网访问地址、目录和端口配置。Git SSH 默认关闭（`DISABLE_SSH=true`），仅同 VPC 内其他 FC 函数通过 FC HTTP 触发器内网地址访问 Gitea 的 Web、API 和 Git HTTP。

## 使用

通过 GitHub Actions 部署：推送 `provider/*` tag（如 `provider/v0.1.0`）触发 `.github/workflows/deploy-provider.yml`，构建 `src/provider` 容器镜像推送到 Docker Hub 与 ACR `quanttide/qtcloud-gitea`，再执行 Terraform apply。workflow 不提供手动触发入口。

本地手动部署：

```sh
cd manifests/terraform

terraform init \
  -backend-config="bucket=quanttide-terraform-state" \
  -backend-config="key=qtcloud-gitea/terraform.tfstate" \
  -backend-config="region=cn-hangzhou"

cp terraform.tfvars.example terraform.tfvars
# 填写 db_password、image（ACR 地址 /quanttide/qtcloud-gitea:<版本>）

terraform plan -var-file=terraform.tfvars
terraform apply -var-file=terraform.tfvars
```

本机凭证通过 `~/.aliyun/config.json` 和 `ALICLOUD_PROFILE=default` 读取；CI 使用 `ALICLOUD_ACCESS_KEY`、`ALICLOUD_SECRET_KEY` 环境变量。

## 前置条件

- quanttide-platform 的状态文件已存在，包含 VPC、交换机、安全组、RDS、NAS 文件系统及挂载点输出。
- 共享 RDS 实例处于运行状态，白名单覆盖 FC 所在交换机网段 `10.0.1.0/24`。
- ACR 仓库 `quanttide/qtcloud-gitea` 已由主账号创建（PUBLIC，FC 免凭证直拉），镜像标签由 `provider/*` tag 派生（workflow 只推不建仓库）。
- NAS 上 Gitea 目录由容器启动脚本首次运行时自动创建并设置属主 `1000:1000`。

## 注意事项

- 数据库密码会进入 Terraform 状态和 FC 环境变量，后续需要迁移到密钥管理或配置中心。
- 当前 alicloud provider 未提供 FC 弹性伸缩配置资源；最大实例数需要继续在控制台或 `aliyun fc` CLI 设置为 1。Terraform 默认不配置预留实例（`fc_provisioned_instances = 0`），实例按请求启动并在空闲后释放。
- Gitea 不绑定自定义域名；FC HTTP 触发器公网 URL 已关闭，其他 FC 函数需与 Gitea FC 位于同一 VPC，使用 `terraform output fc_http_intranet_url` 得到的内网地址访问。
- `qtcloud provider` 与 Gitea FC 同处平台 VPC 与安全组，可直接把 `fc_http_intranet_url` 作为基址访问 Gitea，方式与 `qtcloud` 访问 `qtcloud-pi` 的私网基址一致，无需额外流量令牌。
- Gitea 的 `domain` 默认值与当前部署的 FC 内网触发器主机名一致；若重建函数或触发器导致内网地址变化，需同步更新 `variables.tf` 的 `domain` 默认值并重新 apply。
- 不绑定自定义域名，不触发 FC 自定义域名的阿里云 ICP 备案校验。
- Gitea 数据桶已创建并授权给 FC 角色；Gitea 的 S3/MinIO 存储需要单独验证并注入静态访问凭据，不要把访问密钥写入仓库。
- 机器/API 接入使用 Gitea 本地机器账号与 PAT；口令与令牌由调用方密钥管理保存，不写入仓库或 Terraform 状态。
- 数据桶和 RDS 数据库均设置了 `prevent_destroy`，销毁前需先确认数据备份和恢复路径。
