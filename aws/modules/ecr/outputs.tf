output "ecr_repository_urls" {
  description = "Map of ECR repository name -> repository URL สำหรับนำไป push Image จาก GitHub Actions หรือ Docker CLI"
  value       = { for name, repo in aws_ecr_repository.this : name => repo.repository_url }
}

output "repository_arns" {
  description = "Map of ECR repository name -> full ARN of the repository"
  value       = { for name, repo in aws_ecr_repository.this : name => repo.arn }
}
