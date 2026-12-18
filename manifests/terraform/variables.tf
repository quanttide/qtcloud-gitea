variable "region" {
  description = "阿里云地域"
  type        = string
  default     = "cn-hangzhou"
}

variable "project" {
  description = "项目名（资源命名前缀）"
  type        = string
  default     = "qtcloud-gitea"
}

variable "environment" {
  description = "环境：dev / prod"
  type        = string
  default     = "prod"
}

variable "db_name" {
  description = "RDS 数据库名（创建在系统级共享实例上）"
  type        = string
  default     = "qtcloud_gitea"
}

variable "db_username" {
  description = "RDS 数据库账号名"
  type        = string
  default     = "qtcloud_gitea"
}

variable "db_password" {
  description = "RDS 数据库账号密码（8-32 位，含大小写字母与数字）"
  type        = string
  sensitive   = true
}

variable "oss_bucket_name" {
  description = "Gitea 数据桶名（OSS 全局唯一）：LFS、附件、备份、Git Bundle 中转和 CI 产物"
  type        = string
  default     = "qtcloud-gitea-data"
}

variable "image" {
  description = "FC 容器镜像。由 CI 注入（TF_VAR_image 拼接 secret ALIYUN_ACR_REGISTRY 的实例地址）或 terraform.tfvars 提供；实例地址属敏感信息不写默认值"
  type        = string
}

variable "fc_cpu" {
  description = "FC 函数 CPU（vCPU）"
  type        = number
  default     = 2
}

variable "fc_memory" {
  description = "FC 函数内存（MB）"
  type        = number
  default     = 4096
}

variable "fc_disk_size" {
  description = "FC 函数临时磁盘大小（MB）"
  type        = number
  default     = 512
}

variable "fc_timeout" {
  description = "FC 函数超时（秒）"
  type        = number
  default     = 300
}

variable "fc_instance_concurrency" {
  description = "FC 单实例并发请求数"
  type        = number
  default     = 10
}

variable "fc_provisioned_instances" {
  description = "FC 预留实例数（0 表示不配置预留实例）"
  type        = number
  default     = 1
}

variable "fc_internet_access" {
  description = "是否允许 FC 函数访问公网"
  type        = bool
  default     = true
}

variable "fc_nas_user_id" {
  description = "FC 挂载 NAS 和运行 Gitea 容器使用的 UID"
  type        = number
  default     = 1000
}

variable "fc_nas_group_id" {
  description = "FC 挂载 NAS 和运行 Gitea 容器使用的 GID"
  type        = number
  default     = 1000
}

variable "nas_mount_dir" {
  description = "NAS 文件系统挂载到 FC 容器内的目录"
  type        = string
  default     = "/mnt/gitea"
}

variable "domain" {
  description = "Gitea 访问域名"
  type        = string
  default     = "gitea.cloud.quanttide.com"
}

variable "root_url" {
  description = "Gitea 对外根地址（用于生成克隆地址和回调地址）"
  type        = string
  default     = "https://gitea.cloud.quanttide.com/"
}
