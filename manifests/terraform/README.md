# qtcloud-gitea IaC（应用级）

qtcloud-gitea 的应用级 Terraform 配置，在阿里云杭州地域部署自托管 Gitea。

## 范围

本目录管理应用级资源：

- FC 3.0 函数 `qtcloud-gitea-prod`、HTTP 触发器、预留实例和 FC 默认角色 `qtcloud-gitea-prod-fc`。
- Gitea 数据桶 `qtcloud-gitea-data` 及其 FC 角色访问策略。
- 共享 RDS 上的数据库 `qtcloud_gitea` 与账号 `qtcloud_gitea`。

系统级共享资源由 quanttide-platform 管理，本目录通过 `terraform_remote_state` 引用：VPC、交换机 `cn-hangzhou-k`、安全组、RDS 实例、NAS 文件系统与 k、h 两可用区挂载点。

域名 `gitea.cloud.quanttide.com` 的 DNS、TLS 证书和 FC 自定义域名绑定不在本目录管理，证书内容不进入 Terraform 状态。

## 资源与命名

- RDS 数据库：`qtcloud_gitea`，创建在共享 RDS 实例上，账号 `qtcloud_gitea`，权限 `DBOwner`。
- OSS 桶：`qtcloud-gitea-data`，私有、版本控制、SSE-OSS，对象前缀为 `lfs/`、`attachments/`、`backups/`、`bundles/`、`ci/`。
- FC 函数：`qtcloud-gitea-prod`，自定义容器，端口 3000，2 vCPU、4 GiB 内存起步。
- FC 默认角色：`qtcloud-gitea-prod-fc`，授予 VPC 网卡管理权限和数据桶最小读写权限。
- Terraform state：`qtcloud-gitea/terraform.tfstate`，存放在 `quanttide-terraform-state` 桶。

NAS 使用平台共享文件系统 `quanttide-prod` 的 `cn-hangzhou-k` 挂载点，FC 容器内挂载到 `/mnt/gitea`。Gitea 使用独占目录 `/mnt/gitea/qtcloud-gitea-prod`：

```text
/mnt/gitea/qtcloud-gitea-prod/
├── data/
│   └── conf/
└── repositories/
```

FC 通过 Gitea 环境变量注入数据库、域名、目录和端口配置。Git SSH 默认关闭（`DISABLE_SSH=true`），对外使用 FC HTTP 触发器或自定义域名提供 HTTPS 访问。

## 使用

```sh
cd manifests/terraform

terraform init \
  -backend-config="bucket=quanttide-terraform-state" \
  -backend-config="key=qtcloud-gitea/terraform.tfstate" \
  -backend-config="region=cn-hangzhou"

cp terraform.tfvars.example terraform.tfvars
# 填写 db_password、image

terraform plan -var-file=terraform.tfvars
terraform apply -var-file=terraform.tfvars
```

本机凭证通过 `~/.aliyun/config.json` 和 `ALICLOUD_PROFILE=default` 读取；CI 使用 `ALICLOUD_ACCESS_KEY`、`ALICLOUD_SECRET_KEY` 环境变量。

## 前置条件

- quanttide-platform 的状态文件已存在，包含 VPC、交换机、安全组、RDS、NAS 文件系统及挂载点输出。
- 共享 RDS 实例处于运行状态，白名单覆盖 FC 所在交换机网段 `10.0.1.0/24`。
- ACR 中已有可被 FC 同地域拉取的 Gitea 镜像，并在 `image` 变量中填写固定版本标签。
- NAS 上预建 Gitea 目录，属主与 FC 挂载 UID/GID 一致：

```sh
mkdir -p /mnt/gitea/qtcloud-gitea-prod/data/conf \
  /mnt/gitea/qtcloud-gitea-prod/repositories
chown -R 1000:1000 /mnt/gitea/qtcloud-gitea-prod
```

## 注意事项

- 数据库密码会进入 Terraform 状态和 FC 环境变量，后续需要迁移到密钥管理或配置中心。
- 当前 alicloud provider 未提供 FC 弹性伸缩配置资源；最大实例数需要继续在控制台或 `aliyun fc` CLI 设置为 1，Terraform 只管理预留实例 `target=1`。
- Gitea 数据桶已创建并授权给 FC 角色；Gitea 的 S3/MinIO 存储需要单独验证并注入静态访问凭据，不要把访问密钥写入仓库。
- 数据桶和 RDS 数据库均设置了 `prevent_destroy`，销毁前需先确认数据备份和恢复路径。
