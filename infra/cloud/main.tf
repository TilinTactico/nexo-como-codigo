# NEXO como Código — Nube (cld-app01, Azure for Students)
# OpenTofu: aprovisiona la VM del portal de trazabilidad en Azure.
# La configuración (Docker, portal, WireGuard) la hace el rol Ansible
# cloud_portal; aquí solo va la infraestructura.
#
# Imagen verificada (6 dic 2026): Debian 13 oficial en Azure Marketplace,
# publisher "Debian", offer "debian-13", sku "13-gen2" (URN
# Debian:debian-13:13-gen2:latest). Fuente: listado oficial de imágenes
# de Debian y guías de despliegue (ver README).
# Provider verificado (6 dic 2026): hashicorp/azurerm 5.16.0 (última en
# el Terraform Registry). En azurerm 5.x el registro de Resource
# Providers ya no es automático: se fija "legacy" para conservar el
# comportamiento de 4.x (ver provider "azurerm" abajo).

terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "5.16.0"
    }
  }
}

provider "azurerm" {
  features {}

  subscription_id = var.subscription_id

  # azurerm 5.0 cambió el valor por defecto a "none" (no registra ningún
  # Resource Provider y el apply falla si falta uno). "legacy" registra
  # los necesarios, como en 4.x.
  resource_provider_registrations = "legacy"
}

locals {
  tags = {
    proyecto    = "NEXO como Código"
    responsable = "Integrante C"
    sede        = "cld-app01"
  }
}

resource "azurerm_resource_group" "nexo" {
  name     = "rg-nexo"
  location = var.location
  tags     = local.tags
}

resource "azurerm_virtual_network" "nexo" {
  name                = "vnet-nexo-cloud"
  address_space       = ["10.20.1.0/24"]
  location            = azurerm_resource_group.nexo.location
  resource_group_name = azurerm_resource_group.nexo.name
  tags                = local.tags
}

resource "azurerm_subnet" "nexo" {
  name                 = "snet-cld-app01"
  resource_group_name  = azurerm_resource_group.nexo.name
  virtual_network_name = azurerm_virtual_network.nexo.name
  address_prefixes     = ["10.20.1.0/24"]
}

resource "azurerm_public_ip" "cld" {
  name                = "pip-cld-app01"
  location            = azurerm_resource_group.nexo.location
  resource_group_name = azurerm_resource_group.nexo.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}

resource "azurerm_network_security_group" "cld" {
  name                = "nsg-cld-app01"
  location            = azurerm_resource_group.nexo.location
  resource_group_name = azurerm_resource_group.nexo.name
  tags                = local.tags

  # 5432 (Postgres) NO se abre aquí: la BD solo se alcanza por el túnel
  # WireGuard (10.10.99.0/24); el NSG la deja cerrada a internet.

  security_rule {
    name                       = "SSH"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "22"
    source_address_prefix      = var.allowed_ssh_cidr
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "HTTP"
    priority                   = 110
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "80"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "HTTPS"
    priority                   = 120
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_port_range          = "*"
    destination_port_range     = "443"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }

  security_rule {
    name                       = "WireGuard"
    priority                   = 130
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Udp"
    source_port_range          = "*"
    destination_port_range     = "51820"
    source_address_prefix      = "*"
    destination_address_prefix = "*"
  }
}

resource "azurerm_network_interface" "cld" {
  name                = "nic-cld-app01"
  location            = azurerm_resource_group.nexo.location
  resource_group_name = azurerm_resource_group.nexo.name
  tags                = local.tags

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = azurerm_subnet.nexo.id
    private_ip_address_allocation = "Static"
    private_ip_address            = "10.20.1.4"
    public_ip_address_id          = azurerm_public_ip.cld.id
  }
}

resource "azurerm_network_interface_security_group_association" "cld" {
  network_interface_id      = azurerm_network_interface.cld.id
  network_security_group_id = azurerm_network_security_group.cld.id
}

resource "azurerm_linux_virtual_machine" "cld" {
  name                = "cld-app01"
  location            = azurerm_resource_group.nexo.location
  resource_group_name = azurerm_resource_group.nexo.name
  size                = var.vm_size
  admin_username      = var.admin_username
  tags                = local.tags

  network_interface_ids = [azurerm_network_interface.cld.id]

  # Solo SSH con llave; sin contraseña. La imagen oficial de Debian 13
  # es Gen2 (UEFI), compatible con la familia B (B2ls_v2 por defecto).
  admin_ssh_key {
    username   = var.admin_username
    public_key = var.ssh_public_key
  }

  disable_password_authentication = true

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
    disk_size_gb         = 30
  }

  source_image_reference {
    publisher = "Debian"
    offer     = "debian-13"
    sku       = "13-gen2"
    version   = "latest"
  }
}
