# Nube NEXO — cld-app01 en Azure for Students (OpenTofu)

Infraestructura como código de la VM del portal de trazabilidad. La
configuración (Docker, portal, WireGuard) la hace el rol Ansible
`cloud_portal`; aquí solo va la infraestructura.

## Qué crea

- Grupo de recursos `rg-nexo` en `southcentralus` (Texas, la región más
  cercana a México).
- VNet `10.20.1.0/24` y subnet para la VM.
- IP pública estática Standard y NIC con IP privada fija `10.20.1.4`.
- NSG con `22/TCP` (SSH), `80/TCP`, `443/TCP` y `51820/UDP` (WireGuard).
  El `5432` de Postgres **no** se abre: la BD solo se alcanza por el
  túnel WireGuard (`10.10.99.0/24`).
- VM `cld-app01`: `Standard_B2ls_v2` (2 vCPU, 4 GiB), Debian 13 oficial
  (publisher `Debian`, offer `debian-13`, sku `13-gen2`), disco OS de
  30 GiB Standard SSD, solo SSH con llave (sin contraseña).

El túnel WireGuard usa la red `10.10.99.0/24`: la nube es `10.10.99.2`
y el peer del laboratorio (`hua-mon01`) es `10.10.99.1`. Así `cld-app01`
queda en `10.10.99.2`, como dice la línea base del proyecto.

## Requisitos

- **OpenTofu** >= 1.6 (`tofu --version`). Instalación: repositorio apt
  oficial de OpenTofu (ver https://opentofu.org/docs/intro/install/deb/)
  o binario desde https://github.com/opentofu/opentofu/releases.
- **Azure CLI** (`az --version`): https://learn.microsoft.com/cli/azure/install-azure-cli.
- **Suscripción Azure for Students activada** (crédito de 100 USD por
  12 meses, sin tarjeta). Verificar con `az account show`.

## Autenticación

La forma simple para el proyecto es `az login` (el provider usa la
sesión de Azure CLI). Alternativa: service principal con variables de
entorno `ARM_CLIENT_ID`, `ARM_CLIENT_SECRET`, `ARM_TENANT_ID` y
`ARM_SUBSCRIPTION_ID`. La suscripción también se pasa con
`-var subscription_id=...` o con `ARM_SUBSCRIPTION_ID`. **Nunca**
escribir credenciales en los `.tf` ni en el repo.

## Uso (desde el ctl, en `infra/cloud/`)

```bash
# 1. Preparar variables (se crea localmente, NO se sube al repo)
cat > terraform.tfvars <<'EOF'
subscription_id = "00000000-0000-0000-0000-000000000000"
ssh_public_key  = "ssh-ed25519 AAAA... comentario"
EOF

# 2. Inicializar y revisar el plan
tofu init
tofu plan

# 3. Crear la VM
tofu apply

# 4. Ver la IP pública (para SSH, el inventario y el portal)
tofu output public_ip
```

Después del `apply`, dar de alta el host en el inventario de Ansible
(`ansible/inventory/hosts.ini`, grupo `[cloud]`):

```ini
[cloud]
cld-app01 ansible_host=<IP pública de tofu output> ansible_user=azureuser ansible_ssh_private_key_file=~/.ssh/id_ed25519
```

Y correr el rol `cloud_portal` (ver su README).

## Destrucción (evidencia para el curso)

```bash
tofu destroy
```

Verificar que ya no queda nada:

```bash
az group show --name rg-nexo
# Debe responder: ResourceGroupNotFound (el grupo ya no existe)
tofu show
# Debe mostrar que no hay recursos en el estado
```

Guardar la salida del `destroy` y del `az group show` como evidencia
de destrucción por código.

## Costos aproximados (precios de lista, dic 2026)

| Concepto | Costo |
| --- | --- |
| VM `Standard_B2ls_v2` Linux (2 vCPU, 4 GiB) | ~30 USD/mes en southcentralus |
| IP pública Standard estática | ~3.65 USD/mes |
| Disco OS 30 GiB Standard SSD | ~2–3 USD/mes |
| **Total estimado** | **~36–40 USD/mes encendida 24/7** |

El crédito de Azure for Students (100 USD) cubre unos 2.5 meses
encendida todo el tiempo; para el proyecto (unas semanas) alcanza.
**Destruir la VM con `tofu destroy` al terminar** para no gastar el
crédito. Los primeros 100 GiB de salida a internet al mes son gratis.

## Nota: tamaño de VM Standard_B2ls_v2

La familia B v1 (B1s, B2s) está restringida en suscripciones nuevas
desde julio de 2026 y se retira en noviembre de 2028, así que una
suscripción nueva puede rechazarla. Por eso el valor por defecto en
`variables.tf` ya es `Standard_B2ls_v2` (mismos 2 vCPU y 4 GiB,
mismo precio, ~30 USD/mes): no hay que cambiar nada. Solo si el
`apply` falla por cuota o capacidad, probar otra región o tamaño.

## Fuentes

- Terraform Registry, provider `hashicorp/azurerm` 5.16.0 (última
  versión verificada el 6 dic 2026) y su guía de actualización a 5.0
  (el registro de Resource Providers dejó de ser automático).
- Listado oficial de imágenes de Debian y guías de despliegue de
  Debian 13 en Azure (URN `Debian:debian-13:13-gen2:latest`).
- Precios de lista de Azure (API de precios minoristas) y
  documentación de Azure for Students.
