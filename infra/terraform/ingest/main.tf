data "aws_caller_identity" "current" {}

locals {
  artifacts_bucket = "${var.project}-artifacts-${data.aws_caller_identity.current.account_id}"
}

module "storage" {
  source        = "../modules/storage"
  bucket_name   = local.artifacts_bucket
  force_destroy = true
}

module "ecr" {
  source   = "../modules/ecr"
  project  = var.project
  services = ["ingestion"]
}

module "github_role" {
  source      = "../modules/github_role"
  name        = "${var.project}-gha-ingest"
  github_repo = var.github_repo

  policy_json = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "EcrAuth"
        Effect   = "Allow"
        Action   = "ecr:GetAuthorizationToken"
        Resource = "*"
      },
      {
        Sid    = "EcrPushPull"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability",
          "ecr:InitiateLayerUpload",
          "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload",
          "ecr:PutImage",
          "ecr:BatchGetImage",
          "ecr:GetDownloadUrlForLayer"
        ]
        Resource = module.ecr.repository_arns
      },
      {
        Sid      = "WriteVectorDB"
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:AbortMultipartUpload"]
        Resource = ["arn:aws:s3:::${module.storage.bucket_name}/vector_db/*"]
      }
    ]
  })
}
