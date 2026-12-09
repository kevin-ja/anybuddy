data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

locals {
  account_id       = data.aws_caller_identity.current.account_id
  region           = data.aws_region.current.name
  artifacts_bucket = "${var.project}-artifacts-${local.account_id}"
  tfstate_bucket   = "${var.project}-tfstate-${local.account_id}"
}

module "network" {
  source             = "../modules/network"
  project            = var.project
  vpc_cidr           = var.vpc_cidr
  public_subnet_cidr = var.public_subnet_cidr
}

module "ecr" {
  source   = "../modules/ecr"
  project  = var.project
  services = ["api", "bot"]
}

module "ansible_bucket" {
  source        = "../modules/storage"
  bucket_name   = "${var.project}-ansible-${local.account_id}"
  force_destroy = true
}

module "ec2_role" {
  source              = "../modules/ec2_role"
  project             = var.project
  artifacts_bucket    = local.artifacts_bucket
  ansible_bucket      = module.ansible_bucket.bucket_name
  ssm_transfer_prefix = var.ssm_transfer_prefix
}

module "compute" {
  source           = "../modules/compute"
  project          = var.project
  ami_id           = var.ami_id
  instance_type    = var.instance_type
  root_volume_gb   = var.root_volume_gb
  instance_profile = module.ec2_role.instance_profile_name
  vpc_id           = module.network.vpc_id
  subnet_id        = module.network.public_subnet_id
}

module "github_role" {
  source      = "../modules/github_role"
  name        = "${var.project}-gha-serve"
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
        Sid    = "EcrPush"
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
        Sid      = "ReadTfstate"
        Effect   = "Allow"
        Action   = ["s3:GetObject"]
        Resource = ["arn:aws:s3:::${local.tfstate_bucket}/${var.tfstate_key}"]
      },
      {
        Sid      = "AnsibleSsmTransfer"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = ["arn:aws:s3:::${module.ansible_bucket.bucket_name}/${var.ssm_transfer_prefix}/*"]
      },
      {
        Sid      = "AnsibleSsmBucketLookup"
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:GetBucketLocation"]
        Resource = ["arn:aws:s3:::${module.ansible_bucket.bucket_name}"]
      },
      {
        Sid    = "DiscoverManagedInstances"
        Effect = "Allow"
        Action = [
          "ssm:DescribeInstanceInformation",
          "ssm:GetConnectionStatus"
        ]
        Resource = "*"
      },
      {
        Sid      = "OpenSessionOnAppInstance"
        Effect   = "Allow"
        Action   = ["ssm:StartSession"]
        Resource = "arn:aws:ec2:${local.region}:${local.account_id}:instance/*"
        Condition = {
          StringEquals = {
            "ssm:resourceTag/Role" = "${var.project}-app"
          }
        }
      },
      {
        Sid    = "OpenSessionWithDocument"
        Effect = "Allow"
        Action = ["ssm:StartSession"]
        Resource = [
          "arn:aws:ssm:${local.region}::document/AWS-StartSSHSession",
          "arn:aws:ssm:${local.region}:${local.account_id}:document/SSM-SessionManagerRunShell"
        ]
      },
      {
        Sid      = "CloseOwnSession"
        Effect   = "Allow"
        Action   = ["ssm:TerminateSession", "ssm:ResumeSession"]
        Resource = "arn:aws:ssm:${local.region}:${local.account_id}:session/*"
      }
    ]
  })
}
