output "monitor_server_public_ip" {
  description = "Public IP of the monitor server"
  value       = aws_instance.monitor_server.public_ip
}

output "target_server_public_ip" {
  description = "Public IP of the target server"
  value       = aws_instance.target_server.public_ip
}

output "monitor_server_private_ip" {
  description = "Private IP of the monitor server"
  value       = aws_instance.monitor_server.private_ip
}

output "target_server_private_ip" {
  description = "Private IP of the target server"
  value       = aws_instance.target_server.private_ip
}

output "latency_endpoint" {
  description = "URL to access latency metrics"
  value       = "http://${aws_instance.monitor_server.public_ip}:8080/metrics"
}