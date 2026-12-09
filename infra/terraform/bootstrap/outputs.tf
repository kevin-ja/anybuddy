output "tfstate_bucket" {
  description = "Bucket del estado. Va en la variable TFSTATE_BUCKET del repo de GitHub."
  value       = aws_s3_bucket.tfstate.id
}
