# Salidas de la nube NEXO (cld-app01). La IP pública es la que se usa
# para SSH, para el portal por HTTPS y para dar de alta el host
# cld-app01 en el inventario de Ansible.

output "public_ip" {
  description = "IP pública de cld-app01 (SSH, portal por HTTPS y endpoint del túnel WireGuard)."
  value       = azurerm_public_ip.cld.ip_address
}

output "private_ip" {
  description = "IP privada de cld-app01 dentro de la VNet (10.20.1.4)."
  value       = azurerm_network_interface.cld.private_ip_address
}

output "vm_name" {
  description = "Nombre de la VM."
  value       = azurerm_linux_virtual_machine.cld.name
}

output "resource_group" {
  description = "Grupo de recursos de Azure."
  value       = azurerm_resource_group.nexo.name
}
