output "api_endpoint" {
  description = "Internal DNS name of the API server NLB."
  value       = aws_lb.apiserver.dns_name
}

output "control_plane_instance_id" {
  description = "Use with: aws ssm start-session --target <id>"
  value       = aws_instance.control_plane.id
}

output "node_security_group_id" {
  value = aws_security_group.nodes.id
}

output "worker_asg_names" {
  value = { for k, v in aws_autoscaling_group.worker : k => v.name }
}
