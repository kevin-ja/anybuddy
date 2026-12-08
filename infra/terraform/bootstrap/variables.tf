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

variable "tfstate_key" {
  description = "Key del estado del stack principal dentro del bucket."
  type        = string
  default     = "tfstate/anybuddy.tfstate"
}
