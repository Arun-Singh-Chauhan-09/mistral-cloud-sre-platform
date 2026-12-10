terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # S3 native state locking (use_lockfile) - no DynamoDB table needed since TF 1.10.
  # CI runs `terraform init -backend=false`; this backend is only used for a real apply.
  backend "s3" {
    bucket       = "REPLACE-ME-tfstate-bucket"
    key          = "mistral-cloud-sre-platform/aws/terraform.tfstate"
    region       = "eu-central-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      project = "mistral-cloud-sre-platform"
    }
  }
}
