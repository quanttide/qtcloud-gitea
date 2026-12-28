locals {
  # 应用级资源命名：<app>-<env>（系统级资源由 quanttide-platform 管理）
  app_name_prefix = "${var.project}-${var.environment}"

  # 独占 NAS 挂载点即 Gitea 工作根：/mnt/qtcloud-gitea
  # 其下直接是 repositories/、data/、log/，不再叠加 project-env 子目录
  gitea_app_dir = var.nas_mount_dir

  # 访问根：当前为 FC 公网触发器域名（部署验收用）；网关适配层上线后切换
  gitea_root_url = "https://${var.domain}/"

  # Gitea 内部令牌派生自数据库密码，不依赖访问入口，避免入口变化导致密钥轮转
  gitea_secret_key     = sha256("${var.project}:${var.environment}:${var.db_password}:secret-key")
  gitea_internal_token = sha256("${var.project}:${var.environment}:${var.db_password}:internal-token")
}
