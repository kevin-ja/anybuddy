variable "name" {
  description = "Nombre del rol y de su política."
  type        = string
}

variable "github_repo" {
  description = "owner/repo de GitHub autorizado a asumir el rol vía OIDC."
  type        = string
}

variable "policy_json" {
  description = "Lo que el rol puede hacer, en JSON."
  type        = string
}
