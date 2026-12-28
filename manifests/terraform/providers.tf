# 阿里云凭证通过环境变量（ALICLOUD_ACCESS_KEY/SECRET_KEY 或 ALICLOUD_PROFILE）注入，不写入代码
provider "alicloud" {
  region = var.region
}

# 远程状态：OSS（与系统级平台状态同桶，key 按应用隔离）
# terraform init \
#   -backend-config="bucket=quanttide-terraform-state" \
#   -backend-config="key=qtcloud-gitea/terraform.tfstate" \
#   -backend-config="region=cn-hangzhou"
terraform {
  backend "oss" {}
}
