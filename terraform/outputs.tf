output "bastion_public_ip" {
  description = "Elastic IP address associated with the Bastion Host"
  value       = aws_eip.bastion.public_ip
}

output "bastion_private_ip" {
  description = "Private VPC IP address of the Bastion Host"
  value       = aws_instance.bastion.private_ip
}

output "app_server_private_ip" {
  description = "Private IP of the App Server"
  value       = aws_instance.app_server.private_ip
}

output "monitoring_server_private_ip" {
  description = "Private IP of the Monitoring Server"
  value       = aws_instance.monitoring_server.private_ip
}
