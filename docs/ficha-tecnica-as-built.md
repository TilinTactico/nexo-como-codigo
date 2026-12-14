# Ficha Técnica As-Built — NEXO como Código

- **Organización:** Grupo Sierra Verde Agroindustrial S.A. de C.V.
- **Proyecto:** NEXO como Código (Unidades 1–8)
- **Versión del código (commit base):** `346bf32` (rama `main`, actualizado con `fix/cordoba-smb-autologon`)
- **Fecha de validación:** 9 de diciembre de 2026 (revalidación E2E: 11 de diciembre de 2026)
- **Responsables:**
  - **Integrante A (Xalapa):** Jesús Onofre Rodríguez Cortés
  - **Integrante B (Coatepec):** Yazmín Rodríguez Salazar
  - **Integrante C (Córdoba / Huatusco / Nube):** Khristian Pommier Gómez

---

## 1. Plataforma de Virtualización, Contenedores y Nube

| Plano | Plataforma / Herramienta | Tipo | Definición como código |
| :--- | :--- | :--- | :--- |
| Laboratorio local | VirtualBox 7 + Vagrant | Hipervisor Tipo 2 (alojado) | `infra/local/Vagrantfile` |
| Nube pública | Microsoft Azure (Azure for Students, región `northcentralus`) | IaaS + Blob Storage | `infra/cloud/*.tf` (OpenTofu) |
| Contenedores | Docker Engine + Docker Compose v2 | Virtualización a nivel de SO | Roles Ansible (`community.docker`) |
| Configuración | Ansible + Ansible Vault | Gestión declarativa e idempotente | `ansible/site.yml` (9 roles) |

---

## 2. Inventario de Nodos (VMs Locales y Nube)

| Hostname | Sede | SO / Box o Imagen | IP Red Interna (`10.10.0.0/16`) | IP WireGuard (`10.10.99.0/24`) | Recursos (vCPU / RAM / Almacenamiento) | Gestión / Roles Ansible |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `ctl-nexo01` | Control | Debian GNU/Linux 13 (trixie) | `10.10.10.5` | N/A | 2 vCPU / 1.9 GB | Nodo de control (`Makefile`, Ansible, OpenTofu, Azure CLI, `pre-commit`) |
| `xal-id01` | Xalapa | Debian 12 (`bento/debian-12`) | `10.10.10.10` | N/A | 2 vCPU / 2 GB RAM | SSH (`vagrant`) — `common`, `xalapa_iam`, `zabbix_agent` |
| `coa-sto01` | Coatepec | Debian 12 (`bento/debian-12`) | `10.10.20.10` | N/A | 2 vCPU / 2 GB RAM / Disco SO + 2 discos virtuales de 2 GB para RAID 1 (`mdadm`) | SSH (`vagrant`) — `common`, `coatepec_mail`, `coatepec_storage`, `zabbix_agent` |
| `cor-win01` | Córdoba | Windows Server 2025 Standard (`gusztavvargadr/windows-server-2025-standard` v`2601.0.0`) | `10.10.30.10` | N/A | 2 vCPU / 4 GB RAM | WinRM NTLM `:5985` (`vagrant`) — `cordoba_win` |
| `hua-mon01` | Huatusco | Debian 13 (`bento/debian-13`) | `10.10.40.10` | `10.10.99.1` | 2 vCPU / 2 GB RAM | SSH (`vagrant`) — `common`, `huatusco_mon`, `backup_trazabilidad` |
| `cld-app01` | Nube (Azure) | Debian 13 (`debian-13` / `13-gen2`) | IP pública dinámica (`cloud_public_ip`) / VNet `10.20.1.0/24` (`10.20.1.4`) | `10.10.99.2` | Azure `Standard_B2as_v2` (`northcentralus`), disco OS 30 GB (`StandardSSD_LRS`) | SSH (`azureuser`) — `common`, `cloud_portal`, `zabbix_agent` |

> **Nota de direccionamiento en nube:** `ansible/host_vars/cld-app01.yml` lee `cloud_public_ip` desde `ansible/group_vars/all/vars.yml` (ejemplo medido en la corrida del 9 de diciembre: `135.232.188.153`), centralizando el cambio tras cada `tofu apply`.

---

## 3. Servicios en Contenedores

| Servicio | Nodo | Imagen y etiqueta exacta | Red / Resolución | Persistencia | Propósito |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Keycloak | `xal-id01` | `quay.io/keycloak/keycloak:26.0` | NAT host `8443` -> `443` | Base de datos dedicada (`postgres:16-alpine`) | Proveedor de identidad SSO (OIDC + PKCE y SAML 2.0) |
| BD de Keycloak | `xal-id01` | `postgres:16-alpine` | Red interna Docker | Volumen persistente | Almacenamiento de realms, clientes y federación LDAP |
| Zabbix Server / Web / BD | `hua-mon01` | `zabbix/zabbix-server-pgsql:alpine-7.2-latest`, `zabbix/zabbix-web-nginx-pgsql:alpine-7.2-latest`, `postgres:16-alpine` | Red bridge Compose + NAT host `8080` -> `8080` | Volumen BD | Monitoreo de los 5 nodos, SAML 2.0 y alertas SMTP |
| Zabbix Agent 2 | `hua-mon01` | `zabbix/zabbix-agent2:alpine-7.2-latest` | DNS interno Docker (`zabbix-agent2`, `useip: 0`) | Efímero | Auto-monitoreo estable independiente de la IP bridge |
| Portal Trazabilidad (Flask) + Proxy | `cld-app01` | Imagen local Flask (`build`) + `nginx:alpine` | Proxy inverso HTTPS (`443`) | Stateless | Consulta y registro de lotes con autenticación OIDC |
| BD de Trazabilidad | `cld-app01` | `postgres:16-alpine` | Red privada Compose | Volumen BD + `pg_dump` | Base de datos de lotes agroindustriales |

---

## 4. Red, Enrutamiento y Puertos Expuestos

- **Red privada del laboratorio (`nexo-net`):** `10.10.0.0/16` (red interna aislada de VirtualBox entre sedes).
- **Túnel sitio-a-nube (WireGuard):** subred `10.10.99.0/24` entre `hua-mon01` (`10.10.99.1`, router hacia `10.10.0.0/16`) y `cld-app01` (`10.10.99.2`, VNet `10.20.1.0/24`) por `51820/udp`, validado bidireccionalmente.
- **DNS corporativo:** BIND9 autoritativo en `xal-id01` (`10.10.10.10`) para el dominio `sierraverde.test`.
- **Reenvíos NAT declarados en `infra/local/Vagrantfile`:**
  - `xal-id01`: `guest: 443 -> host: 8443` (`auto_correct: true`, complementado en el anfitrión con `REDIRECT` de `iptables` en Linux o `netsh interface portproxy` en Windows, documentados en `README.md`).
  - `hua-mon01`: `guest: 8080 -> host: 8080` para acceso al panel web de Zabbix (`http://127.0.0.1:8080`).
- **Seguridad perimetral en Azure (NSG):** exposición restringida a HTTP (`80`, redirección a HTTPS), HTTPS (`443`), WireGuard (`51820/udp`) y SSH administrativo (`22`); en el host, UFW limita PostgreSQL (`5432`) exclusivamente al túnel `10.10.99.0/24`.

---

## 5. Servicios Nativos, Almacenamiento y Respaldos

- **Directorio e identidad (`xal-id01`):** OpenLDAP (`slapd`) con unidades organizacionales por sede federadas con Keycloak; cuenta de validación `prueba.xalapa`.
- **Correo electrónico (`coa-sto01`):** Postfix + Dovecot + OpenDKIM para `sierraverde.test`, con registros SPF, DKIM y DMARC configurados por código y recepción verificada de alertas desde Zabbix.
- **Almacenamiento redundante (`coa-sto01`):** Arreglo RAID 1 por software (`mdadm`, `/dev/md0`) sobre dos discos virtuales de 2 GB; recurso compartido NAS vía NFS (`no_root_squash`) para Linux y Samba/SMB para Windows Server 2025 (`cor-win01`), con reconexión automática persistente tras reinicio mediante la tarea programada `NexoMountNAS` (`C:\ProgramData\nexo\mount-nas.ps1` con permisos NTFS restringidos y `cmdkey`). En `hua-mon01` el recurso NFSv4.2 se monta en modo no bloqueante (`soft,timeo=30,retrans=2,_netdev,nofail`) con detección previa de estados `hard` u obsoletos (`ESTALE`) y desmontaje forzado automático antes de remontar tras una reconstrucción de Coatepec.
- **Política de respaldos y restauración:** Respaldo automatizado diario (`01:30` hrs) de PostgreSQL 16 (`postgres:16-alpine`, filtrando `transaction_timeout` emitido por `pg_dump 17` en Debian 13) hacia doble destino: NAS local en Coatepec y Azure Blob Storage (`stnexobackups` / contenedor `backups-trazabilidad`). Restauración validada con `ansible-playbook restore_trazabilidad.yml` (`COPY 3` y recuperación íntegra de lotes).

---

## 6. Endurecimiento y Controles de Seguridad

- **Secretos fuera del repositorio:** Credenciales cifradas con `ansible-vault` (`ansible/group_vars/all/vault.yml`) y escaneo automático en cada validación con `gitleaks` vía `pre-commit` (`make lint`).
- **Estado de IaC aislado:** Archivos `.tfstate`, variables locales y llaves privadas excluidos en `.gitignore`.
- **Inicio de sesión único y rotación de credenciales:** Portal Flask protegido por OIDC + PKCE y Zabbix por SAML 2.0 contra Keycloak/LDAP; contraseña del administrador de Zabbix 7.2 actualizada vía API (`user.update` con `current_passwd`).
- **Estabilidad de red, agentes y autorrecuperación:** Blindaje de `dhcpcd` en Debian 13 (`common`), registro del agente de `hua-mon01` mediante DNS interno (`zabbix-agent2`, `useip: 0`), purga automática de caché ARP en `ctl-nexo01` mediante regla `sudoers` de mínimo privilegio (`/etc/sudoers.d/nexo-arp-flush` limitada a `ip neigh del 10.10.*`), inyección efímera (`chmod 600` + `trap`) de salidas de OpenTofu en `make sync-config`, y política de reinicio automático en Windows SCM (`failure_actions` a 10 s, 30 s y 60 s con `failure_reset_period_sec: 86400`) para `Zabbix Agent 2` en `cor-win01`.

---

## 7. Línea Base de Construcción y Validación (9 dic 2026)

- **Construcción limpia total:** `21m 19s` (`make provision-local` `9m 52s`, `make provision-cloud` `1m 41s`, 1er `make configure` `9m 32s` con `failed=0`, `make test && make lint` `14s`).
- **Idempotencia:** 2ª corrida de `make configure` en `5m 01s` sin deriva de configuración.
- **Pruebas automatizadas y E2E:** Xalapa `10/10`, Coatepec `16/16`, `make lint` aprobado y pruebas E2E `5/5` (WireGuard, OIDC, SAML, alerta SMTP y respaldo/restauración).
- **Validación de resiliencia y DR por nodo (13 dic 2026):** Destrucción y reconstrucción verificada de los 4 nodos locales (`xal-id01` en `23m 24s`, `hua-mon01` en `28m 49s`, `coa-sto01` en caliente con autorrecuperación NFS y `cor-win01` con reinicio automático de `Zabbix Agent 2`), cerrando con `failed=0`, `unreachable=0` y 5/5 hosts disponibles en Zabbix.
