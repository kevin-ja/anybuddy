output "artifacts_bucket" {
  description = "Bucket con el output de la ingesta (vector_db/)."
  value       = module.storage.bucket_name
}

output "ecr_repository_urls" {
  description = "URL del repo ECR de la imagen de ingesta."
  value       = module.ecr.repository_urls
}

output "gha_role_arn" {
  description = "ARN del rol que asumen build-ingest e ingest vía OIDC (variable AWS_ROLE_ARN_INGEST del repo)."
  value       = module.github_role.role_arn
}
