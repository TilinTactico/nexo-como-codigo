# ADR-04: Nube pública para el portal de trazabilidad (Azure for Students)

- **Estado:** Aceptado
- **Fecha:** 6 de diciembre de 2026
- **Responsable:** Khristian Pommier Gómez (Integrante C)
- **Ámbito:** Despliegue del portal de trazabilidad en nube pública (`cld-app01`).

## Contexto

El curso exige al menos un servicio crítico del sistema en nube pública, a elección del equipo. El laboratorio local (VirtualBox) ya cubre Xalapa, Coatepec, Córdoba y Huatusco; falta el portal de trazabilidad (`cld-app01`, `10.10.99.2`), que debe ser público por HTTPS, con su base de datos, y conectado al laboratorio por VPN para que el Integrante B respalde la BD y Zabbix lo monitoree. El equipo no tiene presupuesto: la nube debe salir de un programa gratuito para estudiantes. El portal aún no existe como aplicación, así que se construye uno mínimo (Flask + Postgres) para el contenedor.

## Opciones consideradas

### A. Azure for Students (elegida)

Crédito de 100 USD por 12 meses, sin tarjeta, con verificación de estudiante. Portal, CLI y OpenTofu (provider `azurerm`) maduros. Región `northcentralus` (Iowa), la más cercana a México de las 5 que permite la política de la suscripción (ver Consecuencias).

### B. AWS Academy

Cuenta de laboratorio sin tarjeta, pero es un entorno de aprendizaje con límite de tiempo y servicios, no una cuenta AWS completa: menos control sobre la red y la VM, y el acceso caduca. El provider de OpenTofu (`aws`) también es maduro, pero el sandbox limita el diseño (VPC, IPs, tiempos).

### C. Oracle Cloud Free Tier

Recursos Always Free sin costo (VMs AMD y Arm, almacenamiento y red incluidos), sin tarjeta. Es el más generoso en cómputo gratuito, pero el equipo no tiene experiencia con OCI, su provider de OpenTofu es menos usado en el curso y la disponibilidad de las VMs gratuitas varía por región (capacidad).

## Criterios de comparación

Costo (crédito gratuito y qué cubre), necesidad de tarjeta, cercanía de la región a México, facilidad de uso (portal, CLI, provider de OpenTofu), control sobre red y VM, experiencia del equipo y qué pasa cuando se acaba el crédito.

## Decisión

- **Proveedor: Azure for Students**, región `northcentralus`.
- **VM `cld-app01`:** `Standard_B2as_v2` (AMD, 2 vCPU, 4 GiB), Debian 13 oficial (publisher `Debian`, offer `debian-13`, sku `13-gen2`), disco OS de 30 GiB Standard SSD, solo SSH con llave.
- **Infraestructura con OpenTofu** (`infra/cloud/`): grupo de recursos `rg-nexo`, VNet `10.20.1.0/24`, VM con IP privada `10.20.1.4`, IP pública estática Standard (centralizada en `cloud_public_ip` dentro de `ansible/group_vars/all/vars.yml`; ejemplo inicial: `20.25.253.143`) y NSG con `22/TCP`, `80/TCP`, `443/TCP` y `51820/UDP`, además de Storage Account `stnexobackups` con contenedor privado `backups-trazabilidad` (`infra/cloud/storage.tf`) (el `5432` de Postgres no se abre a internet: solo por el túnel).
- **Red:** túnel WireGuard en `10.10.99.0/24` (nube `10.10.99.2`, laboratorio `10.10.99.1` en `hua-mon01`); el laboratorio inicia la conexión porque está detrás de NAT. Verificado: handshake activo, ping sin pérdida y Postgres `5432` alcanzable por el túnel.
- **Implementación:** PR #8 (infra OpenTofu, rol `cloud_portal`, inventario y Vault).
- **Portal:** Flask + Postgres 16 en contenedores Docker, Nginx con HTTPS y certificado autofirmado (sin dominio público no hay Let's Encrypt; queda como mejora).

### Respuestas a las preguntas clave de la capa

- **¿Costo estimado mensual?** Aproximadamente `36–40 USD/mes` con la VM encendida 24/7 (`Standard_B2as_v2` ~30 USD + IP pública estática Standard ~3.65 USD + disco OS 30 GiB Standard SSD ~2–3 USD + almacenamiento LRS mínimo), cubiertos con el crédito educativo de `100 USD`. El consumo real medido durante el desarrollo fue de **`$7.35 USD`** antes de la destrucción (`docs/evidencias/cierre-azure.md`).
- **¿Región y latencia?** Región `northcentralus` (Iowa), la más cercana a México entre las cinco regiones autorizadas por la política de Azure for Students. En las pruebas de carga con `k6` desde `hua-mon01` atravesando el túnel WireGuard y Nginx TLS, la latencia medida fue de **84.6 ms de media** (`p95 = 96.26 ms` a 5 VUs y `88.61 ms` a 20 VUs), muy por debajo del umbral de `500 ms`.
- **¿Riesgo de dependencia del proveedor (*vendor lock-in*)?** Mitigado en la capa de aplicación y configuración: el portal Flask, PostgreSQL 16 y Nginx corren en Docker Compose y se despliegan con el rol agnóstico `cloud_portal` de Ansible sobre Debian 13 estándar. Migrar a otro proveedor (AWS, GCP u OCI) solo exige reemplazar los archivos `.tf` del proveedor `azurerm` en `infra/cloud/` y cambiar el adaptador de subida de Azure Blob (`backup_trazabilidad`) por un destino compatible con S3.

## Consecuencias aceptadas

- **Positivas:** sin tarjeta, 100 USD de crédito, región cercana, OpenTofu con `azurerm` 5.16.0 y documentación amplia; la VM se crea y se destruye por código (`tofu apply` / `tofu destroy`), con evidencia para el curso.
- **Negativas / riesgos:**
  - El crédito cubre unos 2.5 meses con la VM encendida 24/7 (~36–40 USD/mes): hay que destruir la VM al terminar el proyecto; cuando el crédito se acaba, la suscripción pasa a pago por uso sin pausa.
  - La política `Allowed resource deployment regions` de la suscripción solo permite 5 regiones (`belgiumcentral`, `brazilsouth`, `swedencentral`, `canadacentral`, `northcentralus`); `southcentralus` fue rechazado con 403 y se eligió `northcentralus`, la más cercana a México de las permitidas.
  - La familia B v1 (`Standard_B2s`) está restringida en suscripciones nuevas desde julio de 2026 y se retira en noviembre de 2028; además `Standard_B2ls_v2` no tenía capacidad en `northcentralus` (409 `SkuNotAvailable`), por eso se eligió `Standard_B2as_v2` (AMD, mismos 2 vCPU y 4 GiB, mismo precio).
  - Sin dominio público no hay Let's Encrypt: el certificado es autofirmado y el navegador avisa; la API y k6 usan `-k`.
  - El túnel depende del intercambio de llaves con `hua-mon01` y de que el laboratorio inicie la conexión (NAT); los demás hosts del laboratorio necesitan una ruta a `10.10.99.0/24` vía `10.10.40.10`.
  - Azure for Students exige verificación de estudiante y el crédito no se renueva.

## Fuentes consultadas

- Documento del proyecto integrador (Administración Avanzada de Servicios, Dr. Juan Carlos Jiménez Márquez): nube a elección del equipo; sugiere Azure for Students y AWS Academy.
- Terraform Registry, provider `hashicorp/azurerm` 5.16.0 (última versión verificada el 6 dic 2026) y su guía de actualización a 5.0.
- Listado oficial de imágenes de Debian y guías de despliegue de Debian 13 en Azure (URN `Debian:debian-13:13-gen2:latest`).
- Precios de lista de Azure (API de precios minoristas) y documentación de Azure for Students, AWS Academy y Oracle Cloud Free Tier.
- Guía de Arranque del equipo NEXO como Código y línea base del proyecto (Gemini).

---
Firmado: Khristian Pommier Gómez, Integrante C.
