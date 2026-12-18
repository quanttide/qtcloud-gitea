locals {
  # 应用级资源命名：<app>-<env>（系统级资源由 quanttide-platform 管理）
  app_name_prefix = "${var.project}-${var.environment}"

  # 共享 NAS 文件系统上按应用前缀隔离 Gitea 目录
  gitea_app_dir = "${var.nas_mount_dir}/${local.app_name_prefix}"
}
