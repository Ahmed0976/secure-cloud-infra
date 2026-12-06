output "bastion_public_ip" {
  description = "Public IP of the Bastion Host"
  value       = aws_instance.bastion.public_ip
}

output "app_server_private_ip" {
  description = "Private IP of the App Server"
  value       = aws_instance.app_server.private_ip
}

output "monitoring_server_private_ip" {
  description = "Private IP of the Monitoring Server"
  value       = aws_instance.monitoring_server.private_ip
}
