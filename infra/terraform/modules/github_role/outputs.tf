output "role_arn" {
  description = "ARN del rol; va en la variable AWS_ROLE_ARN_<SISTEMA> del repo."
  value       = aws_iam_role.this.arn
}
