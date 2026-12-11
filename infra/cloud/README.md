# Nube NEXO — `cld-app01` y Azure Blob Storage (OpenTofu)

Infraestructura como código en Microsoft Azure (Azure for Students). La configuración de servicios (Docker, portal Flask, PostgreSQL, Nginx HTTPS, WireGuard y Zabbix Agent) corre a cargo de Ansible (`cloud_portal`, `common` y `zabbix_agent`); aquí se declara únicamente la infraestructura en nube.

## Qué crea (`main.tf` + `storage.tf`)

- Grupo de recursos `rg-nexo` en `northcentralus` (región más cercana a México entre las permitidas por la política de Azure for Students).
- VNet `vnet-nexo-cloud` (`10.20.1.0/24`) y subred `snet-cld-app01`.
- IP pública estática Standard (`pip-cld-app01`) y NIC (`nic-cld-app01`) con IP privada fija `10.20.1.4`.
- NSG (`nsg-cld-app01`) con `22/TCP` (SSH), `80/TCP` (redirección a HTTPS), `443/TCP` (HTTPS) y `51820/UDP` (WireGuard). El puerto `5432` de PostgreSQL **no** se expone a internet: solo es accesible por el túnel WireGuard (`10.10.99.0/24`).
- VM `cld-app01`: `Standard_B2as_v2` (AMD, 2 vCPU, 4 GiB), Debian 13 oficial (`Debian:debian-13:13-gen2:latest`), disco OS de 30 GiB `StandardSSD_LRS`, solo autenticación SSH con llave.
- Storage Account `stnexobackups` (`Standard_LRS`, `StorageV2`, TLS 1.2 mínimo, sin acceso público) y contenedor privado `backups-trazabilidad` para los respaldos externos de PostgreSQL.

## Requisitos

- **OpenTofu** >= 1.6 (`tofu --version`).
- **Azure CLI** (`az --version`) autenticado con `az login`.
- **Suscripción Azure for Students** activa (`az account show`).

## Uso (desde `ctl-nexo01`, en `infra/cloud/`)

```bash
# 1. Preparar variables locales (ignoradas por .gitignore, nunca subir al repo)
cat > terraform.tfvars <<'EOF'
subscription_id = "00000000-0000-0000-0000-000000000000"
ssh_public_key  = "ssh-ed25519 AAAA... comentario"
EOF

# 2. Inicializar, planificar y aplicar (o usar `make provision-cloud`)
tofu init
tofu plan
tofu apply

# 3. Obtener IP pública y cadena de conexión del Blob Storage
tofu output -raw public_ip
tofu output -raw storage_connection_string
```

Después de `tofu apply`, actualizar las dos salidas en Ansible antes de ejecutar `make configure`:
1. **`ansible/group_vars/all/vars.yml`:** asignar la nueva IP a `cloud_public_ip` (la consumen `host_vars/cld-app01.yml`, `xalapa_iam` y `huatusco_mon`).
2. **`ansible/group_vars/all/vault.yml`:** actualizar `vault_blob_connection_string` mediante `ansible-vault edit`.

## Pausa y destrucción (control de costos)

- **Pausar cobro de cómputo conservando la IP estática:**
  ```bash
  az vm deallocate -g rg-nexo -n cld-app01
  # Para volver a encender:
  az vm start -g rg-nexo -n cld-app01
  ```
- **Destruir todos los recursos (10 recursos en `rg-nexo`):**
  ```bash
  tofu destroy
  az group show --name rg-nexo   # Debe devolver ResourceGroupNotFound
  ```

## Costos y notas de SKU

- **SKU por defecto (`Standard_B2as_v2`):** la familia B v1 (`Standard_B2s`) está restringida en suscripciones nuevas y `Standard_B2ls_v2` arrojó `SkuNotAvailable` en `northcentralus`; `Standard_B2as_v2` ofrece 2 vCPU y 4 GiB a costo equivalente (~30 USD/mes 24/7).
- **Costo real medido en el proyecto:** `$7.35 USD` de los `$100.00 USD` de crédito de Azure for Students (ver `docs/evidencias/cierre-azure.md`).