# -- QUE VERSION USAR --
# Para correr este script necesitas tener instalado Terraform versión 1.10 o 
# superior, y necesitas bajarte el 'traductor' oficial de AWS (versión 5.x)
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  # -- DONDE GUARDAR LA MEMORIA --
  # No guardes la MEMORIA en mi disco duro. Súbela a internet, específicamente al
  # baúl (bucket S3) que crea bootstrap/. Sus datos están en backend.hcl, que
  # escribe ese mismo bootstrap: terraform init -backend-config=backend.hcl

  # MEMORIA = Es la "memoria" de Terraform. Cuando creas el servidor, Terraform 
  # genera un archivo oculto donde anota exactamente qué creó y cómo se llama en 
  # la vida real. Así, si mañana cambias el código para añadir un segundo servidor, 
  # Terraform mira su "memoria", se da cuenta de que el primero ya existe y 
  # solo crea el segundo, en lugar de duplicarlo todo
  backend "s3" {}
}

# -- QUE PROVIDER USAR --
# PROVIDER = servicio cloud que se utilizará
# -- CON QUE CUENTA CONECTARSE --
# Las credenciales NO se escriben aca y no hay claves fijas en ningun lado.
# Son temporales y Terraform las toma solo del entorno:
#   - en tu maquina: de la sesion SSO del perfil AWS_PROFILE (la abre el setup)
#   - en GitHub Actions: del rol que asume el workflow por OIDC
# Asi no hay secretos guardados en el disco ni commiteados por accidente.
provider "aws" {
  region = var.aws_region


  # A absolutamente TODO lo que construyas a partir de ahora, pégale automáticamente 
  # una etiqueta que diga Project = Anybuddy y ManagedBy = terraform". 
  # Así, cuando veas la factura de AWS, sabrás exactamente qué gastó este proyecto.
  default_tags {
    tags = {
      Project   = var.project
      ManagedBy = "terraform"
    }
  }
}
