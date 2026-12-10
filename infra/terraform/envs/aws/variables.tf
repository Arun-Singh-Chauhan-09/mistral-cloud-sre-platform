variable "region" {
  description = "AWS region. eu-central-1 (Frankfurt) keeps data in the EU."
  type        = string
  default     = "eu-central-1"
}

variable "environment" {
  description = "Environment name used in tags."
  type        = string
  default     = "demo"
}

variable "cluster_name" {
  description = "Kubernetes cluster name."
  type        = string
  default     = "inference-sre"
}

variable "vpc_cidr" {
  description = "VPC CIDR block."
  type        = string
  default     = "10.40.0.0/16"
}

variable "worker_count" {
  description = "CPU worker nodes."
  type        = number
  default     = 2
}

variable "gpu_worker_count" {
  description = "GPU worker nodes (0 = pool defined, no cost)."
  type        = number
  default     = 0
}

variable "monthly_budget_eur" {
  description = "Monthly cost budget that triggers an alert at 80% forecast."
  type        = number
  default     = 60
}

variable "budget_alert_email" {
  description = "Email address for budget alerts."
  type        = string
}
