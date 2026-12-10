variable "name" {
  description = "Prefix for resource names."
  type        = string
}

variable "cluster_name" {
  description = "Kubernetes cluster name, used for subnet discovery tags."
  type        = string
}

variable "region" {
  description = "AWS region (for the S3 endpoint service name)."
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR block."
  type        = string
  default     = "10.40.0.0/16"
}

variable "az_count" {
  description = "Number of availability zones to spread subnets over."
  type        = number
  default     = 2

  validation {
    condition     = var.az_count >= 1 && var.az_count <= 3
    error_message = "az_count must be between 1 and 3."
  }
}

variable "nat_instance_type" {
  description = "Instance type of the NAT instance (Graviton, smallest size)."
  type        = string
  default     = "t4g.nano"
}

variable "flow_log_retention_days" {
  description = "CloudWatch retention for VPC flow logs."
  type        = number
  default     = 30
}

variable "logs_kms_key_arn" {
  description = "KMS key ARN used to encrypt CloudWatch log groups."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
