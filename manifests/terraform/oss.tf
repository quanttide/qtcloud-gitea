# Gitea 数据桶：LFS、附件、备份、Git Bundle 中转和 CI 产物
# 对象前缀约定：lfs/、attachments/、backups/、bundles/、ci/
resource "alicloud_oss_bucket" "data" {
  bucket            = var.oss_bucket_name
  storage_class     = "Standard"
  resource_group_id = data.terraform_remote_state.platform.outputs.resource_group_id

  versioning {
    status = "Enabled"
  }

  server_side_encryption_rule {
    sse_algorithm = "AES256"
  }

  lifecycle {
    prevent_destroy = true
  }

  tags = {
    project     = var.project
    environment = var.environment
  }
}

resource "alicloud_oss_bucket_acl" "data" {
  bucket = alicloud_oss_bucket.data.bucket
  acl    = "private"
}

# FC 角色对该桶的最小读写权限（只授权本桶，不授权 OSS 全量）
resource "alicloud_ram_policy" "fc_oss" {
  policy_name = "${local.app_name_prefix}-fc-oss"
  description = "qtcloud-gitea FC 角色访问 Gitea 数据桶"

  policy_document = jsonencode({
    Version = "1"
    Statement = [{
      Effect = "Allow"
      Action = [
        "oss:GetObject",
        "oss:PutObject",
        "oss:DeleteObject",
        "oss:ListObjects",
        "oss:GetBucketInfo",
        "oss:AbortMultipartUpload",
        "oss:ListParts",
      ]
      Resource = [
        "acs:oss:*:*:${alicloud_oss_bucket.data.bucket}",
        "acs:oss:*:*:${alicloud_oss_bucket.data.bucket}/*",
      ]
    }]
  })
}
