variable "project" {
  description = "Prefijo de nombres."
  type        = string
}

variable "artifacts_bucket" {
  description = "Bucket de la ingesta, de donde el EC2 baja vector_db/."
  type        = string
}

variable "ansible_bucket" {
  description = "Bucket que el conector aws_ssm de Ansible usa de buzón para pasarle ficheros al EC2."
  type        = string
}

variable "ssm_transfer_prefix" {
  description = "Prefijo del buzón de Ansible dentro de ansible_bucket. Lo impone el conector (<instance_id>/<ruta_remota>)."
  type        = string
}
