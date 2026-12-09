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
  description = "owner/repo de GitHub autorizado a asumir el rol del servicio vía OIDC. Lo pasa setup/ desde GITHUB_REPO de .env."
  type        = string
}

variable "tfstate_key" {
  description = "Key del estado de este stack en el bucket del tfstate. Tiene que coincidir con la de backend.hcl y con TFSTATE_KEY de los workflows de deploy, que leen de ahí el instance_id."
  type        = string
  default     = "tfstate/serve.tfstate"
}

variable "ssm_transfer_prefix" {
  description = "Prefijo S3 que el conector aws_ssm de Ansible usa de buzón para copiar ficheros al EC2. El conector arma la key como <instance_id>/<ruta_remota> y no admite configurarlo, así que el comodín i-* es el único patrón que matchea."
  type        = string
  default     = "i-*"
}

variable "vpc_cidr" {
  description = "Rango de direcciones IP privadas de la VPC del proyecto."
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidr" {
  description = "Rango de la subnet pública donde vive el EC2."
  type        = string
  default     = "10.0.1.0/24"
}

variable "ami_id" {
  description = "AMI de Amazon Linux 2023, fijada a mano. Si se pidiera la mas reciente, cambiaria sola cada vez que Amazon publica una imagen y eso reemplazaria el EC2 (y su IP publica) sin que nadie lo decida. Para ver si hay una nueva: aws ssm get-parameter --name /aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64 --region us-east-2 --query Parameter.Value --output text"
  type        = string
}

variable "instance_type" {
  description = "Tipo de EC2 que corre los servicios (compose: vector-db, api y bot). La ingesta corre en el runner de GitHub."
  type        = string
  default     = "t3.medium"
}

variable "root_volume_gb" {
  description = "Tamaño del disco raíz del EC2 (aloja la vector DB extraída + imágenes docker)."
  type        = number
  default     = 20
}
