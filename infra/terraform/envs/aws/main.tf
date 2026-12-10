locals {
  tags = {
    project     = "mistral-cloud-sre-platform"
    environment = var.environment
    managed-by  = "terraform"
    owner       = "arun"
  }
}

# One customer-managed key for EBS and CloudWatch Logs, with rotation.
data "aws_caller_identity" "current" {}

# In a KMS *key policy*, resources = "*" means "this key", not every resource.
#trivy:ignore:AVD-AWS-0057
data "aws_iam_policy_document" "kms" {
  statement {
    sid       = "AccountAdmin"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }

  statement {
    sid = "CloudWatchLogs"
    actions = [
      "kms:Encrypt*",
      "kms:Decrypt*",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:Describe*",
    ]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["logs.${var.region}.amazonaws.com"]
    }
  }

  # EC2 Auto Scaling launches encrypted volumes on our behalf.
  statement {
    sid = "AutoScalingEBS"
    actions = [
      "kms:Encrypt",
      "kms:Decrypt",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:DescribeKey",
      "kms:CreateGrant",
    ]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/aws-service-role/autoscaling.amazonaws.com/AWSServiceRoleForAutoScaling"]
    }
  }
}

resource "aws_kms_key" "platform" {
  description             = "${var.cluster_name} EBS and log encryption"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.kms.json
  tags                    = local.tags
}

resource "aws_kms_alias" "platform" {
  name          = "alias/${var.cluster_name}"
  target_key_id = aws_kms_key.platform.key_id
}

module "network" {
  source = "../../modules/network"

  name             = var.cluster_name
  cluster_name     = var.cluster_name
  region           = var.region
  vpc_cidr         = var.vpc_cidr
  az_count         = 2
  logs_kms_key_arn = aws_kms_key.platform.arn
  tags             = local.tags
}

module "cluster" {
  source = "../../modules/cluster"

  cluster_name       = var.cluster_name
  vpc_id             = module.network.vpc_id
  vpc_cidr           = module.network.vpc_cidr
  private_subnet_ids = module.network.private_subnet_ids
  worker_count       = var.worker_count
  gpu_worker_count   = var.gpu_worker_count
  ebs_kms_key_arn    = aws_kms_key.platform.arn
  tags               = local.tags
}

# Budget guardrail: a demo account should email long before it hurts.
resource "aws_budgets_budget" "monthly" {
  name         = "${var.cluster_name}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_eur)
  limit_unit   = "USD" # AWS budgets are billed in USD; EUR value used as a close enough cap
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.budget_alert_email]
  }
}
