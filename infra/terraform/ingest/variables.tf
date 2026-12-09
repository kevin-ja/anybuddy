variable "aws_region" {
  description = "Región AWS donde vive todo."
  type        = string
  default     = "us-east-2"
}

variable "project" {
  description = "Nombre del proyecto; se usa como prefijo y tag."
  type        = string
  default     = "anybuddy"
}

variable "github_repo" {
  description = "owner/repo de GitHub autorizado a asumir el rol de la ingesta vía OIDC. Lo pasa setup/ desde GITHUB_REPO de .env."
  type        = string
}
