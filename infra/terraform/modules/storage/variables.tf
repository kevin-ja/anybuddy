variable "bucket_name" {
  description = "Nombre del bucket."
  type        = string
}

variable "force_destroy" {
  description = "Si destroy puede borrar el bucket con objetos adentro. Solo para buckets cuyo contenido se regenera."
  type        = bool
  default     = false
}
