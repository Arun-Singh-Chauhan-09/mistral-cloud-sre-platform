variable "cluster_name" {
  description = "Kubernetes cluster name."
  type        = string
}

variable "vpc_id" {
  description = "VPC to run the cluster in."
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR, allowed to reach the API server through the internal NLB."
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnets for nodes and the API server NLB."
  type        = list(string)
}

variable "kubernetes_version" {
  description = "Full Kubernetes version for kubeadm, without the leading v."
  type        = string
  default     = "1.33.5"
}

variable "kubernetes_minor_version" {
  description = "pkgs.k8s.io repository channel, e.g. v1.33. Must match kubernetes_version."
  type        = string
  default     = "v1.33"

  validation {
    condition     = can(regex("^v1\\.[0-9]+$", var.kubernetes_minor_version))
    error_message = "kubernetes_minor_version must look like v1.33."
  }
}

variable "cilium_version" {
  description = "Cilium Helm chart version."
  type        = string
  default     = "1.17.6"
}

variable "gateway_api_version" {
  description = "Gateway API CRD release installed before Cilium."
  type        = string
  default     = "v1.2.1"
}

variable "pod_cidr" {
  description = "Pod network CIDR."
  type        = string
  default     = "10.244.0.0/16"
}

variable "service_cidr" {
  description = "Service network CIDR."
  type        = string
  default     = "10.96.0.0/12"
}

variable "control_plane_instance_type" {
  description = "Control plane instance type."
  type        = string
  default     = "t3.medium"
}

variable "worker_instance_types" {
  description = "Interchangeable CPU worker instance types (more types = better Spot availability)."
  type        = list(string)
  default     = ["m6i.large", "m5.large", "m6a.large"]
}

variable "worker_count" {
  description = "Desired number of CPU workers."
  type        = number
  default     = 2
}

variable "gpu_instance_types" {
  description = "GPU worker instance types."
  type        = list(string)
  default     = ["g5.xlarge", "g6.xlarge"]
}

variable "gpu_worker_count" {
  description = "Desired number of GPU workers. 0 keeps the pool defined but empty (no cost)."
  type        = number
  default     = 0
}

variable "ebs_kms_key_arn" {
  description = "KMS key for EBS root volumes."
  type        = string
}

variable "deletion_protection" {
  description = "Protect the API server NLB from accidental deletion."
  type        = bool
  default     = false
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}
