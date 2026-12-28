# ================================================================
# qtcloud-gitea 独占 NAS（环境级隔离）
# 一环境一个独立文件系统，不与其他应用共享；当前仅 prod。
# Git bare 仓库的在线权威存储；LFS/附件等在切换 OSS S3 后端前也落此盘。
# 规范见 docs/dev-guide/storage-topology.md
# ================================================================

resource "alicloud_nas_access_group" "gitea" {
  access_group_name = "${local.app_name_prefix}-nas"
  access_group_type = "Vpc"
  description       = "qtcloud-gitea-prod-nas-access"
}

resource "alicloud_nas_access_rule" "gitea" {
  access_group_name = alicloud_nas_access_group.gitea.access_group_name
  source_cidr_ip    = "10.0.0.0/16"
  rw_access_type    = "RDWR"
  user_access_type  = "no_squash"
}

# 通用型性能 NFS：Git 需要文件锁与原子 rename；单实例读写，不做多副本共享写
resource "alicloud_nas_file_system" "gitea" {
  protocol_type     = "NFS"
  storage_type      = "Performance"
  description       = "qtcloud-gitea-prod-nas"
  resource_group_id = data.terraform_remote_state.platform.outputs.resource_group_id

  lifecycle {
    prevent_destroy = true
  }

  tags = {
    project     = var.project
    environment = var.environment
    service     = "qtcloud-gitea"
  }
}

# 挂载点放在应用主交换机（与 FC vpc_config 同一 vSwitch）
resource "alicloud_nas_mount_target" "gitea" {
  file_system_id    = alicloud_nas_file_system.gitea.id
  vswitch_id        = data.terraform_remote_state.platform.outputs.vswitch_id
  access_group_name = alicloud_nas_access_group.gitea.access_group_name
  network_type      = "Vpc"
}

output "gitea_nas_file_system_id" {
  description = "qtcloud-gitea 独占 NAS 文件系统 ID"
  value       = alicloud_nas_file_system.gitea.id
}

output "gitea_nas_mount_domain" {
  description = "qtcloud-gitea NAS 挂载点域名（:/ 为远端导出根）"
  value       = alicloud_nas_mount_target.gitea.mount_target_domain
}
