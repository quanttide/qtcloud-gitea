# FC 默认角色：允许 FC 服务挂载弹性网卡访问 VPC 与 NAS（应用级）
resource "alicloud_ram_role" "fc" {
  role_name = "${local.app_name_prefix}-fc"
  assume_role_policy_document = jsonencode({
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = ["fc.aliyuncs.com"] }
    }]
    Version = "1"
  })
  description = "Function Compute 默认角色（qtcloud-gitea）"
}

resource "alicloud_ram_role_policy_attachment" "fc_vpc" {
  policy_name = "AliyunECSNetworkInterfaceManagementAccess"
  policy_type = "System"
  role_name   = alicloud_ram_role.fc.role_name
}

resource "alicloud_ram_role_policy_attachment" "fc_oss" {
  policy_name = alicloud_ram_policy.fc_oss.policy_name
  policy_type = "Custom"
  role_name   = alicloud_ram_role.fc.role_name
}

# 函数计算（FC 3.0）：custom-container 容器镜像，VPC 内网访问 RDS 与 NAS
resource "alicloud_fcv3_function" "this" {
  depends_on = [
    alicloud_ram_role_policy_attachment.fc_vpc,
    alicloud_ram_role_policy_attachment.fc_oss,
  ]

  function_name        = local.app_name_prefix
  description          = "qtcloud-gitea 自托管 Git 仓库服务"
  runtime              = "custom-container"
  handler              = "index.handler" # custom-container 必填占位，实际由容器监听端口决定
  cpu                  = var.fc_cpu
  memory_size          = var.fc_memory
  disk_size            = var.fc_disk_size
  timeout              = var.fc_timeout
  instance_concurrency = var.fc_instance_concurrency
  internet_access      = var.fc_internet_access
  role                 = alicloud_ram_role.fc.arn
  resource_group_id    = data.terraform_remote_state.platform.outputs.resource_group_id

  vpc_config {
    vpc_id            = data.terraform_remote_state.platform.outputs.vpc_id
    vswitch_ids       = [data.terraform_remote_state.platform.outputs.vswitch_id]
    security_group_id = data.terraform_remote_state.platform.outputs.security_group_id
  }

  nas_config {
    user_id  = var.fc_nas_user_id
    group_id = var.fc_nas_group_id
    mount_points {
      server_addr = "${alicloud_nas_mount_target.gitea.mount_target_domain}:/"
      mount_dir   = var.nas_mount_dir
    }
  }

  custom_container_config {
    image = var.image
    port  = 3000

    health_check_config {
      http_get_url          = "/api/healthz"
      initial_delay_seconds = 10
      period_seconds        = 10
      timeout_seconds       = 3
      failure_threshold     = 3
      success_threshold     = 1
    }
  }

  # 配置对齐 Gitea 官方容器：工作目录、配置、仓库和元数据都落在 NAS 的独占前缀下
  # 注意：数据库密码会以敏感值落入 tfstate，后续建议迁移到密钥管理
  environment_variables = {
    USER_UID                     = tostring(var.fc_nas_user_id)
    USER_GID                     = tostring(var.fc_nas_group_id)
    GITEA_WORK_DIR               = local.gitea_app_dir
    GITEA_CUSTOM                 = "${local.gitea_app_dir}/data"
    GITEA__server__APP_DATA_PATH = "${local.gitea_app_dir}/data"
    GITEA__repository__ROOT      = "${local.gitea_app_dir}/repositories"

    # 官方镜像模板里的其余路径默认落在容器临时盘，全部改到 NAS 的应用目录
    GITEA__repository_0X2E_local__LOCAL_COPY_PATH = "${local.gitea_app_dir}/data/tmp/local-repo"
    GITEA__repository_0X2E_upload__TEMP_PATH      = "${local.gitea_app_dir}/data/uploads"
    GITEA__indexer__ISSUE_INDEXER_PATH            = "${local.gitea_app_dir}/data/indexers/issues.bleve"
    GITEA__session__PROVIDER_CONFIG               = "${local.gitea_app_dir}/data/sessions"
    GITEA__picture__AVATAR_UPLOAD_PATH            = "${local.gitea_app_dir}/data/avatars"
    GITEA__picture__REPOSITORY_AVATAR_UPLOAD_PATH = "${local.gitea_app_dir}/data/repo-avatars"
    GITEA__attachment__PATH                       = "${local.gitea_app_dir}/data/attachments"
    GITEA__log__ROOT_PATH                         = "${local.gitea_app_dir}/data/log"
    GITEA__lfs__PATH                              = "${local.gitea_app_dir}/data/lfs"

    GITEA__database__DB_TYPE  = "postgres"
    GITEA__database__HOST     = "${data.terraform_remote_state.platform.outputs.rds_connection_string}:${data.terraform_remote_state.platform.outputs.rds_port}"
    GITEA__database__NAME     = alicloud_db_database.this.data_base_name
    GITEA__database__USER     = alicloud_db_account.this.account_name
    GITEA__database__PASSWD   = var.db_password
    GITEA__database__SSL_MODE = "disable"

    GITEA__security__SECRET_KEY     = local.gitea_secret_key
    GITEA__security__INTERNAL_TOKEN = local.gitea_internal_token

    GITEA__server__DOMAIN      = var.domain
    GITEA__server__ROOT_URL    = local.gitea_root_url
    GITEA__server__HTTP_PORT   = "3000"
    GITEA__server__DISABLE_SSH = "true"

    # 实例已安装：锁安装页、关公开注册（账号由管理员/CLI 创建）
    GITEA__security__INSTALL_LOCK             = "true"
    GITEA__service__DISABLE_REGISTRATION      = "true"
    GITEA__service__ALLOW_ONLY_EXTERNAL_REGISTRATION = "false"

    ALIBABA_CLOUD_ECS_METADATA = alicloud_ram_role.fc.role_name
  }

  tags = {
    project     = var.project
    environment = var.environment
  }

  lifecycle {
    ignore_changes = [log_config]
  }
}

# HTTP 触发器：当前开放公网 URL 供部署验收（独立 Gitea 自带账号/Token 鉴权，注册已关闭）。
# 适配层 + 标准网关（api.quanttide.com/qtcloud-gitea）上线后，改回 disableURLInternet=true，仅 VPC 回源。
resource "alicloud_fcv3_trigger" "http" {
  function_name = alicloud_fcv3_function.this.function_name
  trigger_name  = "http"
  trigger_type  = "http"
  qualifier     = "LATEST"
  description   = "HTTP 入口（网关适配层上线前临时公网可达）"
  trigger_config = jsonencode({
    authType           = "anonymous"
    disableURLInternet = false
    methods            = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
  })
}

# 预留实例（默认不启用）：仅在 fc_provisioned_instances > 0 时为 Gitea 保持常驻
resource "alicloud_fcv3_provision_config" "this" {
  count = var.fc_provisioned_instances > 0 ? 1 : 0

  function_name       = alicloud_fcv3_function.this.function_name
  qualifier           = "LATEST"
  target              = var.fc_provisioned_instances
  always_allocate_cpu = true
}
