output "bucket_name" {
  description = "Nombre del bucket."
  value       = aws_s3_bucket.artifacts.id
}
