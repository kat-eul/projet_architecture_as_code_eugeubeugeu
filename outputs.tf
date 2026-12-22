output "rds_endpoint" {
  value = aws_db_instance.students.address
}

output "application_url" {
  description = "URL HTTP publique de l'application"
  value       = "http://${aws_lb.students.dns_name}"
}

output "load_balancer_dns_name" {
  value = aws_lb.students.dns_name
}

output "vpc_id" {
  description = "ID du VPC créé pour l'application"
  value       = aws_vpc.students.id
}

output "ecr_repository_url" {
  description = "URL du dépôt ECR de l'application"
  value       = aws_ecr_repository.students.repository_url
}
