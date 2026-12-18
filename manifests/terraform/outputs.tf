output "rds_connection_string" {
  description = "系统级共享 RDS 内网连接地址（由 quanttide-platform 管理，已注入 FC 环境变量）"
  value       = data.terraform_remote_state.platform.outputs.rds_connection_string
}

output "db_name" {
  description = "应用数据库名"
  value       = alicloud_db_database.this.data_base_name
}

output "oss_bucket" {
  description = "Gitea 数据桶名"
  value       = alicloud_oss_bucket.data.bucket
}

output "fc_function_name" {
  description = "函数计算函数名"
  value       = alicloud_fcv3_function.this.function_name
}

output "fc_http_intranet_url" {
  description = "FC HTTP 触发器内网地址（同 VPC 内其他 FC 函数，含 qtcloud provider 的访问入口）"
  value       = try(alicloud_fcv3_trigger.http.http_trigger[0].url_intranet, "尚未创建")
}

output "nas_app_dir" {
  description = "Gitea 在共享 NAS 上的应用目录（首次部署前需预建并确认权限）"
  value       = local.gitea_app_dir
}
