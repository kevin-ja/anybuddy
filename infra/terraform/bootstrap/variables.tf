variable "aws_region" {
  description = "Región AWS donde vive el bucket del estado."
  type        = string
  default     = "us-east-2"
}

variable "project" {
  description = "Nombre del proyecto; se usa como prefijo y tag."
  type        = string
  default     = "anybuddy"
}

variable "tfstate_bucket" {
  description = "Nombre del bucket del estado. Vacío: <project>-tfstate-<account_id>, que es único sin elegir nada."
  type        = string
  default     = ""
}

variable "create_github_oidc_provider" {
  description = "Crear el proveedor OIDC de GitHub. false si la cuenta ya tiene uno de otro proyecto: AWS admite uno solo por URL."
  type        = bool
  default     = true
}
