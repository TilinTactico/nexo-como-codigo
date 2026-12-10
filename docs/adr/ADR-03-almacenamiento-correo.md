# ADR-03: Arquitectura de Almacenamiento Redundante (RAID/NAS), Correo Autenticado y Respaldos

- **Estado:** Aceptado
- **Fecha:** 2026-12-09
- **Capa:** Servicios de Sede Coatepec (Correo U3, Almacenamiento U4 y Respaldos doble destino)
- **Responsable:** Yazmín Rodríguez Salazar (Integrante B — Sede Coatepec)

---

## 1. Contexto

Grupo Sierra Verde Agroindustrial requiere desplegar en la sede Coatepec (`coa-sto01`, `10.10.20.10`, Debian 12) dos servicios críticos definidos como código, idempotentes y reproducibles con Ansible:

1. **Correo electrónico interno (`sierraverde.test`):** entrega confiable de alertas de monitoreo desde Zabbix (`hua-mon01`), con autenticación de dominio (SPF, DKIM y DMARC) resuelta mediante el DNS interno de Xalapa (`10.10.10.10`).
2. **Almacenamiento redundante y respaldos:** arreglo RAID por software sobre discos virtuales, NAS compartido para clientes Linux (NFSv4) y Windows Server 2025 (SMB/Samba), y respaldo automático doble destino (NAS local + Azure Blob Storage `stnexobackups`) para PostgreSQL de trazabilidad.

---

## 2. Opciones consideradas

### 2.1 Servicio de correo electrónico
- **Opción A (Elegida): Postfix + Dovecot + OpenDKIM con entrega local en Maildir (sin webmail).** Paquetes nativos de Debian, SASL vía Dovecot, firma RSA-2048 con OpenDKIM (`127.0.0.1:8891`, `libunbound` hacia `10.10.10.10`) y validación directa sobre `/home/zabbix/Maildir/`.
- **Opción B: Postfix + Dovecot + OpenDKIM + Roundcube (webmail sobre Apache/PHP).** Añade interfaz web, pero requiere servidor web, base de datos extra y dependencias PHP que incrementan consumo y tiempo de reconstrucción sin ser requisito para validar alertas ni DKIM.
- **Opción C: Relay SMTP externo administrado.** Evita operar un MTA local, pero depende de internet y de terceros, y no cumple con operar correo interno para `sierraverde.test`.

### 2.2 Almacenamiento redundante, NAS y respaldos
- **Opción A (Elegida): RAID 1 (`mdadm`) + Samba (`smbd`) + NFSv4 (`nfs-kernel-server`) nativos + rol `backup_trazabilidad` (NAS + Azure Blob).** Automatización 100 % declarativa desde `Vagrantfile` y Ansible, soporte de `no_root_squash` para `hua-mon01` y sincronización nube con `azure-storage-blob` en entorno virtual Python.
- **Opción B: Appliance NAS dedicado (OpenMediaVault / TrueNAS).** Orientado a administración web; dificulta la automatización declarativa completa sin pasos manuales y consume mayor RAM.
- **Opción C: ZFS en Linux.** Ofrece snapshots avanzados, pero requiere compilación de módulos DKMS en Debian que eleva el RTO al reconstruir desde cero.

---

## 3. Criterios de comparación

### Correo electrónico

| Criterio | Opción A: Postfix + Dovecot + OpenDKIM (Maildir) | Opción B: Stack + Roundcube | Opción C: Relay SMTP externo |
| :--- | :--- | :--- | :--- |
| **Automatización e idempotencia** | Alta (nativo en Ansible) | Media (Apache/PHP/BD) | Media (API externa) |
| **Consumo de RAM/CPU** | Bajo (~150 MB) | Medio-Alto (~450 MB) | Muy bajo |
| **Cumplimiento U3 (SPF/DKIM/DMARC)** | Completo en `sierraverde.test` | Completo | Parcial (sin dominio `.test`) |
| **RTO en reconstrucción** | Rápido (2 – 3 min) | Moderado (5 – 8 min) | Dependiente de terceros |

### Almacenamiento y respaldos

| Criterio | Opción A: `mdadm` RAID 1 + Samba + NFS + Azure Blob | Opción B: OpenMediaVault / TrueNAS | Opción C: ZFS + DKMS |
| :--- | :--- | :--- | :--- |
| **Compatibilidad Linux (NFS) + Windows (SMB)** | Nativa y directa | Nativa (vía UI) | Nativa |
| **Automatización declarativa** | Total (Vagrant + Ansible) | Baja (gestión por UI) | Media (módulos DKMS) |
| **RTO de aprovisionamiento** | Bajo (6 – 10 min VM completa) | Alto | Medio-Alto |
| **Integración con política doble destino** | Directa (NAS + Azure Blob) | Requiere plugins | Requiere scripts extra |

---

## 4. Decisión

Se selecciona la **Opción A** en ambos componentes:

1. **Correo:** `Postfix` (TCP `25`), `Dovecot` (TCP `143` + SASL) y `OpenDKIM` (`127.0.0.1:8891`, selector `mail`, consulta interna a `10.10.10.10`) entregando en **Maildir** sin Roundcube.
2. **Almacenamiento y NAS:** arreglo **RAID 1 (`/dev/md0`)** con `mdadm` sobre `/dev/sdb` y `/dev/sdc` montado por UUID en `/srv/nas`, compartiendo `/srv/nas/compartido` por **Samba** (`nasuser`, unidad `N:` en `cor-win01`) y **NFSv4** (`10.10.0.0/16` con `no_root_squash` y recarga `exportfs -ra`).
3. **Respaldos y restauración:** rol `backup_trazabilidad` (Fase 7 en `hua-mon01`) que respalda PostgreSQL vía WireGuard (`10.10.99.2:5432`) hacia el NAS local (retención 7 días + SHA-256) y Azure Blob (`stnexobackups/backups-trazabilidad`), junto con `ansible/restore_trazabilidad.yml` (filtro `transaction_timeout` + `psql -X` para PostgreSQL 16).

---

## 5. Consecuencias aceptadas

- **Positivas:** reconstrucción idempotente (`changed=0`), bajo consumo de RAM, menor RTO y credenciales cifradas en `ansible/group_vars/all/vault.yml`.
- **Compromisos asumidos:** validación de buzones vía IMAP/Maildir sin webmail; restricción estricta de `no_root_squash` únicamente a la red interna `10.10.0.0/16`; actualización obligatoria de `vault_blob_connection_string` si se recrea la cuenta `stnexobackups`.

---

## 6. Fuentes consultadas

- Postfix Documentation — *Postfix Configuration and SASL Howto*: https://www.postfix.org/documentation.html
- Dovecot Manual — *Maildir Format and Postfix SASL*: https://doc.dovecot.org/
- OpenDKIM Project — *opendkim.conf(5)*: http://www.opendkim.org/opendkim.conf.5.html
- Linux Kernel RAID Wiki — *mdadm Administration*: https://raid.wiki.kernel.org/
- Samba Official Wiki — *Standalone File Server*: https://wiki.samba.org/
- Microsoft Learn — *Azure Storage Blobs Client Library for Python*: https://learn.microsoft.com/en-us/python/api/overview/azure/storage-blob-readme
- Ansible Documentation — *ansible.builtin & ansible.posix*: https://docs.ansible.com/

---

**Firma del responsable:**  
*Yazmín Rodríguez Salazar*  
Integrante B — Sede Coatepec  
Fecha: 2026-12-09
