# NEXO como Código — Almacenamiento de objetos para respaldos (C1, U4)
#
# Storage Account + Blob Container para los respaldos de la BD de
# trazabilidad. Los crea `tofu apply` y los elimina `tofu destroy` al
# cierre del proyecto. El Integrante B sube los respaldos aquí usando
# la connection string guardada en el Vault de Ansible
# (vault_blob_connection_string).

variable "storage_account_name" {
  description = "Nombre de la Storage Account para respaldos. Debe ser globalmente único en Azure, solo minúsculas y números, 3-24 caracteres. Si 'tofu apply' falla por nombre en uso, cambiar este valor."
  type        = string
  default     = "stnexobackups"
}

variable "backup_container_name" {
  description = "Nombre del Blob Container para los respaldos de la BD de trazabilidad."
  type        = string
  default     = "backups-trazabilidad"
}

resource "azurerm_storage_account" "backups" {
  name                            = var.storage_account_name
  resource_group_name             = azurerm_resource_group.nexo.name
  location                        = azurerm_resource_group.nexo.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  account_kind                    = "StorageV2"
  min_tls_version                 = "TLS1_2"
  allow_nested_items_to_be_public = false

  tags = local.tags
}

resource "azurerm_storage_container" "backups" {
  name                  = var.backup_container_name
  storage_account_id    = azurerm_storage_account.backups.id
  container_access_type = "private"
}

output "storage_account_name" {
  description = "Nombre de la Storage Account de respaldos (se comunica al Integrante B junto con el contenedor)."
  value       = azurerm_storage_account.backups.name
}

output "backup_container_name" {
  description = "Nombre del Blob Container de respaldos."
  value       = azurerm_storage_container.backups.name
}

output "storage_connection_string" {
  description = "Connection string de la Storage Account (sensible). Se guarda cifrado en el Vault de Ansible (vault_blob_connection_string) y NO se commitea. Obtener con 'tofu output -raw storage_connection_string'."
  value       = azurerm_storage_account.backups.primary_connection_string
  sensitive   = true
}
