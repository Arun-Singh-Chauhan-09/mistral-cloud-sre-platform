output "api_endpoint" {
  description = "Internal API server endpoint (reach it through an SSM port-forward)."
  value       = module.cluster.api_endpoint
}

output "control_plane_instance_id" {
  description = "aws ssm start-session --target <this id>"
  value       = module.cluster.control_plane_instance_id
}

output "worker_asg_names" {
  value = module.cluster.worker_asg_names
}
