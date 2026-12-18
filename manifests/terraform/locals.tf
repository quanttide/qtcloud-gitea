locals {
  # 应用级资源命名：<app>-<env>（系统级资源由 quanttide-platform 管理）
  app_name_prefix = "${var.project}-${var.environment}"

  # 共享 NAS 文件系统上按应用前缀隔离 Gitea 目录
  gitea_app_dir = "${var.nas_mount_dir}/${local.app_name_prefix}"

  # Gitea 内部访问根地址由 FC 内网触发器域名派生，避免两处配置漂移
  gitea_root_url = "https://${var.domain}/"

  # Gitea 内部令牌派生自数据库密码，不依赖访问入口，避免入口变化导致密钥轮转
  gitea_secret_key     = sha256("${var.project}:${var.environment}:${var.db_password}:secret-key")
  gitea_internal_token = sha256("${var.project}:${var.environment}:${var.db_password}:internal-token")
}
