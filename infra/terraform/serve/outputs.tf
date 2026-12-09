output "instance_id" {
  description = "ID del EC2 (úsalo como target de la sesión SSM)."
  value       = module.compute.instance_id
}

output "instance_public_ip" {
  description = "IP pública del EC2 (null si no tiene)."
  value       = module.compute.public_ip
}

output "vpc_id" {
  description = "ID de la VPC del proyecto."
  value       = module.network.vpc_id
}

output "instance_role_arn" {
  description = "ARN del rol IAM que asume el EC2."
  value       = module.ec2_role.role_arn
}

output "ecr_repository_urls" {
  description = "URLs de los repos ECR de api y bot (para el docker push y el compose.prod)."
  value       = module.ecr.repository_urls
}

output "ansible_bucket" {
  description = "Bucket que Ansible usa de buzón para pasarle ficheros al EC2. Los workflows de deploy lo leen de aquí."
  value       = module.ansible_bucket.bucket_name
}

output "gha_role_arn" {
  description = "ARN del rol que asumen build-app, deploy-app y deploy-db-vector vía OIDC (variable AWS_ROLE_ARN_SERVE del repo)."
  value       = module.github_role.role_arn
}
