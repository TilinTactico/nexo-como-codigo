# Variables de la nube NEXO (cld-app01, Azure for Students).
# Los secretos (credenciales de Azure) NO van aquí: se pasan por
# variables de entorno (ARM_SUBSCRIPTION_ID, ARM_CLIENT_ID,
# ARM_CLIENT_SECRET, ARM_TENANT_ID) o con `az login`. Ver README.

variable "subscription_id" {
  description = "ID de la suscripción de Azure for Students (se ve con 'az account show --query id -o tsv'). También se puede pasar con la variable de entorno ARM_SUBSCRIPTION_ID."
  type        = string
}

variable "location" {
  description = "Región de Azure. northcentralus (Iowa) es la más cercana a México entre las regiones permitidas en Azure for Students."
  type        = string
  default     = "northcentralus"
}

variable "vm_size" {
  description = "Tamaño de la VM. Standard_B2as_v2 (AMD, 2 vCPU, 4 GiB, familia B v2) es el default: la familia B v1 (Standard_B2s) está restringida en suscripciones nuevas desde julio de 2026 y se retira en nov 2028, así que una suscripción nueva puede rechazarla. B2ls_v2 tiene los mismos specs y precio (~30 USD/mes)."
  type        = string
  default     = "Standard_B2as_v2"
}

variable "admin_username" {
  description = "Usuario administrador de la VM (solo SSH, sin contraseña)."
  type        = string
  default     = "azureuser"
}

variable "ssh_public_key" {
  description = "Llave pública SSH (contenido de ~/.ssh/id_ed25519.pub del ctl). Nunca poner una llave privada aquí."
  type        = string
}

variable "allowed_ssh_cidr" {
  description = "CIDR desde el que se permite SSH (22/TCP). Por defecto abierto; conviene restringirlo a la IP pública del laboratorio cuando se conozca."
  type        = string
  default     = "0.0.0.0/0"
}
