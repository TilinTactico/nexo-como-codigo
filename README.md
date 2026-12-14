# NEXO como Código — Grupo Sierra Verde Agroindustrial

Infraestructura como Código (IaC) y gestión de configuración reproducible para operar las cuatro sedes corporativas, el portal en la nube y el respaldo externo de **Grupo Sierra Verde Agroindustrial**.

## Arquitectura y Topología (`nexo-net: 10.10.0.0/16` + WireGuard `10.10.99.0/24`)

```mermaid
%%{init: {'flowchart': {'htmlLabels': false}}}%%
flowchart TB
    CTL["ctl-nexo01<br/>Control Ansible"]

    subgraph NEXO["Red Interna nexo-net (10.10.0.0/16) — sierraverde.test"]
        XAL["xal-id01 — 10.10.10.10<br/>Xalapa | BIND9 | OpenLDAP<br/>Keycloak 26 HTTPS"]
        COA["coa-sto01 — 10.10.20.10<br/>Coatepec | Postfix/Dovecot/DKIM<br/>RAID 1 | NAS NFS/SMB"]
        COR["cor-win01 — 10.10.30.10<br/>Córdoba | Windows Server 2025<br/>Unidad N: (NexoMountNAS)"]
        HUA["hua-mon01 — 10.10.40.10<br/>Huatusco | WG 10.10.99.1<br/>Zabbix 7.2 (SAML) | Backup PG"]
    end

    subgraph AZURE["Microsoft Azure — northcentralus (OpenTofu)"]
        CLD["cld-app01 — WG 10.10.99.2<br/>Portal Flask (OIDC + PKCE)<br/>PostgreSQL 16"]
        BLOB["Azure Blob Storage<br/>stnexobackups<br/>backups-trazabilidad"]
    end

    CTL -->|SSH| XAL & COA & HUA & CLD
    CTL -->|WinRM| COR
    HUA <==>|WireGuard 10.10.99.0/24| CLD
    HUA -->|pg_dump HTTPS| BLOB
    HUA -->|Copia NFS| COA
    COR -->|SMB N:| COA
    COA & COR & HUA & CLD -.->|DNS / LDAP / SSO| XAL
```

## Tabla de Direccionamiento

| Nodo / Recurso | Sede | SO / Plataforma | IP (`nexo-net` / WG) | FQDN / Alias | Servicios Principales | Responsable |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `ctl-nexo01` | Control | Debian Linux | Red interna (`10.10.10.5`) | `ctl-nexo01` | Ansible, OpenTofu, Azure CLI, `ldap-utils`, `pre-commit` (`gitleaks`) | Integrante A |
| `xal-id01` | Xalapa (Corporativo) | Debian 12 | `10.10.10.10` | `ns1`, `auth`, `ldap.sierraverde.test` | BIND9, OpenLDAP, Keycloak 26 + PostgreSQL + Nginx HTTPS (NAT `8443`) | Integrante A |
| `coa-sto01` | Coatepec | Debian 12 | `10.10.20.10` | `mail`, `nas.sierraverde.test` | Postfix, Dovecot, OpenDKIM, RAID 1 (`md0`) + NAS (NFS/Samba) | Integrante B |
| `cor-win01` | Córdoba | Windows Server 2025 | `10.10.30.10` | `cor-win01.sierraverde.test` | Unidad `N:` persistente (`NexoMountNAS`), agente Zabbix | Integrante B / C |
| `hua-mon01` | Huatusco | Debian 13 | `10.10.40.10` / `10.10.99.1` | `zabbix.sierraverde.test` | Zabbix 7.2 (SAML 2.0, NAT `8080`), WireGuard hub, alertas SMTP, respaldo PG | Integrante C / B |
| `cld-app01` | Nube (Azure) | Debian 13 (`Standard_B2as_v2`) | `10.20.1.4` / `10.10.99.2` (WG) | `portal.sierraverde.test` | Portal Flask de Trazabilidad (OIDC + PKCE), PostgreSQL 16, agente Zabbix | Integrante C |
| `stnexobackups` | Nube (Azure) | StorageV2 (LRS, TLS 1.2) | HTTPS privado | Contenedor `backups-trazabilidad` | Almacenamiento externo de respaldos de PostgreSQL | Integrante C / B |

## Estructura del Repositorio

```text
nexo-como-codigo/
├── Makefile                            # Orquestación unificada (up, configure, test, lint, destroy)
├── ansible/
│   ├── ansible.cfg
│   ├── inventory/hosts.ini
│   ├── group_vars/
│   │   ├── all/vars.yml                # Variables globales y cloud_public_ip
│   │   ├── all/vault.yml               # Secretos cifrados (AES-256)
│   │   └── cloud/vars.yml              # Overrides DNS y Zabbix para Azure
│   ├── host_vars/cld-app01.yml         # Mapeo dinámico de ansible_host -> cloud_public_ip
│   ├── roles/
│   │   ├── common/                     # DNS interno, Chrony NTP, TZ y paquetes base
│   │   ├── xalapa_iam/                 # BIND9, OpenLDAP, Keycloak (realm, OIDC y SAML)
│   │   ├── coatepec_storage/           # RAID 1 (mdadm) y NAS NFS/Samba
│   │   ├── coatepec_mail/              # Postfix, Dovecot y OpenDKIM
│   │   ├── cordoba_win/                # Windows Server 2025, mapeo SMB persistente (NexoMountNAS) y agente Zabbix
│   │   ├── huatusco_mon/               # Zabbix 7.2, SAML, alertas SMTP, WireGuard e iptables
│   │   ├── cloud_portal/               # Portal Flask OIDC + PKCE, PostgreSQL y peer WireGuard
│   │   ├── zabbix_agent/               # Agente Zabbix en nodos Linux (Xalapa, Coatepec y Nube)
│   │   └── backup_trazabilidad/        # Respaldo automático PG (NAS + Azure Blob) y restauración
│   ├── site.yml                        # Playbook maestro (Fases 1 a 7)
│   └── restore_trazabilidad.yml        # Playbook de restauración de PostgreSQL
├── infra/
│   ├── local/Vagrantfile               # VMs del laboratorio en VirtualBox
│   └── cloud/                          # OpenTofu en Azure (main.tf, storage.tf, variables.tf, outputs.tf)
├── docs/
│   ├── adr/                            # Decisiones de arquitectura (ADR-01 a ADR-05)
│   ├── diagramas/                      # Diagrama de arquitectura y red
│   ├── evidencias/                     # Evidencias de cierre en Azure
│   ├── informes/                       # Informe de rendimiento (U2)
│   ├── runbook/                        # Runbooks por integrante (A, B, C) y restauración PG
│   ├── ficha-tecnica-as-built.md       # Ficha técnica consolidada
│   └── declaracion-fuentes-ia.md       # Declaración de uso de fuentes e IA
└── tests/
    ├── smoke_tests.sh                  # Validación E2E de Xalapa (DNS, LDAP, Keycloak)
    └── smoke_tests_coatepec.sh         # Validación E2E de Coatepec (RAID 1, NAS y Correo/DKIM)
```

## Requisitos Previos

- **Equipo anfitrión:** VirtualBox, Vagrant y GNU Make (Windows / Linux).
- **Nube pública:** OpenTofu (`tofu`) y sesión autenticada en Azure CLI (`az login`).
- **Nodo de control (`ctl-nexo01`):** Ansible con colecciones `community.general`, `community.docker` y `ansible.windows`, `ldap-utils`, `pre-commit` y `gitleaks`.
- **Clave del Vault:** Archivo `~/.nexo_vault_pass` fuera del repositorio con permisos `chmod 600`.
- **Limpieza automática de ARP en `ctl-nexo01` (pruebas DR):** para evitar timeouts de capa 2 cuando VirtualBox asigna una MAC nueva al recrear una VM, autorizar únicamente `ip neigh del 10.10.*` sin contraseña:
  ```bash
  IP_BIN=$(readlink -f "$(command -v ip)")
  echo "$USER ALL=(root) NOPASSWD:${IP_BIN} neigh del 10.10.*" | sudo tee /etc/sudoers.d/nexo-arp-flush >/dev/null
  sudo chmod 440 /etc/sudoers.d/nexo-arp-flush && sudo visudo -cf /etc/sudoers.d/nexo-arp-flush
  ```
- **Acceso a Keycloak (`https://auth.sierraverde.test`) desde el equipo anfitrión:** el `Vagrantfile` reenvía el puerto `443` de `xal-id01` al `8443` local (`127.0.0.1:8443`) y Zabbix al `8080` (`http://127.0.0.1:8080`). Para resolver `https://auth.sierraverde.test` sin puerto:
  - **En Windows (PowerShell como Administrador):**
    1. Agregar `127.0.0.1 auth.sierraverde.test` en `C:\Windows\System32\drivers\etc\hosts`.
    2. Crear el proxy de puertos persistente `443 -> 8443`:
       ```powershell
       netsh interface portproxy add v4tov4 listenaddress=127.0.0.1 listenport=443 connectaddress=127.0.0.1 connectport=8443
       ```
  - **En Linux:**
    1. Agregar `127.0.0.1 auth.sierraverde.test` en `/etc/hosts`.
    2. Redirigir `443 -> 8443`:
       ```bash
       sudo iptables -t nat -A OUTPUT -p tcp -d 127.0.0.1 --dport 443 -j REDIRECT --to-port 8443
       ```

## Variables a Definir (Reproducción desde Cero)

Para reproducir la infraestructura en otro entorno sin modificar código, solo se configuran estos tres archivos:

| Archivo | Versionado en Git | Variables requeridas | Propósito |
| :--- | :--- | :--- | :--- |
| `infra/cloud/terraform.tfvars` | No (`.gitignore`) | `subscription_id`, `ssh_public_key`, opcional `allowed_ssh_cidr` | Suscripción de Azure for Students y llave SSH pública de `ctl-nexo01` |
| `ansible/group_vars/all/vars.yml` | Sí | `cloud_public_ip` | IP pública devuelta por `tofu output -raw public_ip` tras `make provision-cloud` |
| `ansible/group_vars/all/vault.yml` | Sí (cifrado AES-256) | `vault_ldap_admin_pass`, `vault_keycloak_admin_pass`, `vault_test_user_pass`, `vault_smtp_zabbix_pass`, `vault_nas_smb_pass`, `vault_win_admin_pass`, `vault_db_trazabilidad_pass`, `vault_winrm_pass`, `vault_zabbix_db_pass`, `vault_zabbix_admin_pass`, `vault_portal_secret_key`, `vault_blob_connection_string` | Credenciales de servicios y cadena de Azure Blob (descifradas con `~/.nexo_vault_pass`) |

- **Permisos del NAS (`coa-sto01`):** acceso SMB autenticado por credenciales cifradas (`nasuser`, montado como `N:` en Córdoba mediante `NexoMountNAS`) y exportación NFS restringida a la red interna `10.10.0.0/16` para los respaldos automatizados desde Huatusco.
- **Integración Continua (CI):** el repositorio incluye flujos en `.github/workflows/` que validan automáticamente la sintaxis de Ansible, OpenTofu y buenas prácticas en cada cambio hacia `main`.

## Despliegue y Operación con `Makefile`

El `Makefile` detecta automáticamente si se ejecuta desde el anfitrión (vía `ssh $(CTL_SSH)`, por defecto `ctl-nexo01`) o dentro de `ctl-nexo01`:

| Comando | Acción |
| :--- | :--- |
| `make help` | Muestra el resumen de comandos disponibles |
| `make up` | Flujo completo: `provision-local` + `provision-cloud` + `configure` + `test` |
| `make provision-local` | Levanta las 4 VMs del laboratorio en VirtualBox con `vagrant up` |
| `make provision-cloud` | Aprovisiona la VM y el Storage Account en Azure con `tofu init` y `tofu apply` |
| `make configure` | Ejecuta `ansible-playbook site.yml` (Fases 1 a 7, idempotente) |
| `make deploy-all` | Ejecuta `provision-cloud` seguido de `sync-config` en un solo flujo |
| `make sync-config` | Purga `known_hosts` y caché ARP local (`10.10.x.10`), inyecta en memoria `cloud_public_ip` y `vault_blob_connection_string` desde `tofu output` (archivo temporal `0600` con `trap`) y corre `site.yml` sin editar `vars.yml` ni `vault.yml` (soporta `LIMIT=<host>`) |
| `make test` | Corre `tests/smoke_tests.sh` y `tests/smoke_tests_coatepec.sh` |
| `make lint` | Valida `--syntax-check` de Ansible y ejecuta `pre-commit` con `gitleaks` |
| `make destroy` | Elimina los recursos en Azure (`tofu destroy`) y destruye las VMs locales (`vagrant destroy -f`) |

### Validación de idempotencia y restauración de respaldos

```bash
# Segunda corrida de configuración: convergencia estable con failed=0
make configure

# Restauración de emergencia de la BD de trazabilidad
cd ~/nexo-como-codigo/ansible
ansible-playbook restore_trazabilidad.yml --vault-password-file ~/.nexo_vault_pass
```

## Tiempos de Ejecución

Mediciones obtenidas en una construcción completa desde un entorno vacío (`main` + hotfix de Zabbix 7.2, 9 de diciembre de 2026):

| Etapa | Comando | Tiempo medido | Resultado verificado |
| :--- | :--- | :--- | :--- |
| Aprovisionamiento local | `make provision-local` | 9m 52s | 4 VMs arriba (Debian 12/13 y Windows Server 2025), sin error de FQDN |
| Aprovisionamiento nube | `make provision-cloud` | 1m 41s | 10 recursos creados en Azure (VM, VNet, NSG, IP pública y Storage Account) |
| Configuración inicial | `make configure` (1ª corrida) | 9m 32s | `failed=0` en los 5 nodos; servicios integrados (OIDC, SAML, WireGuard, SMTP, NAS/Blob) |
| Validación de idempotencia | `make configure` (2ª corrida) | 5m 01s | Convergencia estable (sin deriva de estado) |
| Pruebas y auditoría | `make test && make lint` | 14s | Xalapa 10/10, Coatepec 16/16, sintaxis Ansible y `gitleaks` aprobados |
| **Total construcción limpia** | Ciclo completo (1ª corrida + test) | **21m 19s** | Infraestructura híbrida operativa con los 5 hosts en verde en Zabbix |
| Destrucción limpia (Azure) | `tofu destroy` | 2m 44s | 10 recursos destruidos, 0 recursos activos en Azure (ver `docs/evidencias/cierre-azure.md`) |

### Pruebas de recuperación ante desastres (DR por nodo, 13 de diciembre de 2026)

| Escenario | Procedimiento | Tiempo `make sync-config` | Resultado verificado |
| :--- | :--- | :--- | :--- |
| Destrucción y reconstrucción de `xal-id01` | `vagrant destroy -f xal-id01 && vagrant up xal-id01` + `make sync-config` | 23m 24s | `failed=0`, `unreachable=0`; purga ARP automática y 5/5 hosts en Zabbix |
| Destrucción y reconstrucción de `hua-mon01` | `vagrant destroy -f hua-mon01 && vagrant up hua-mon01` + `make sync-config` | 28m 49s | `failed=0`, `unreachable=0`; resincronización automática de WireGuard con `cld-app01` y 5/5 en Zabbix |
| Destrucción en caliente de `coa-sto01` | `vagrant destroy -f coa-sto01 && vagrant up coa-sto01` + `make sync-config` | Verificado | `failed=0`, `unreachable=0`; desmontaje automático de NFS obsoleto (`ESTALE`) y remontaje `soft` en `hua-mon01` |
| Destrucción y reconstrucción de `cor-win01` | `vagrant destroy -f cor-win01 && vagrant up cor-win01` + `make sync-config` | Verificado | `failed=0`, `unreachable=0`; política de reinicio automático (`10s/30s/60s`) en `Zabbix Agent 2` y 5/5 en Zabbix |

> **Nota de reproducibilidad:** Al usar `make deploy-all` o `make sync-config` ya no es necesario modificar `vars.yml` ni `vault.yml` tras recrear Azure, pues las salidas de OpenTofu se inyectan de forma efímera en tiempo de ejecución. Si ejecutas `make configure` de forma manual, actualiza primero `cloud_public_ip` en `ansible/group_vars/all/vars.yml` y `vault_blob_connection_string` en `ansible/group_vars/all/vault.yml`.

## Datos de Integración y Convenciones

- **Edición de secretos:** Nunca almacenar credenciales en texto plano. Editar únicamente con:
  ```bash
  EDITOR=nano ansible-vault edit ansible/group_vars/all/vault.yml --vault-password-file ~/.nexo_vault_pass
  ```
- **Identidad y SSO (Xalapa):**
  - DNS interno: `10.10.10.10` (`sierraverde.test`)
  - OpenLDAP Base DN: `dc=sierraverde,dc=test` (`ldap://10.10.10.10:389`)
  - OIDC Discovery: `https://auth.sierraverde.test/realms/sierraverde/.well-known/openid-configuration`
  - Cliente OIDC Portal: `portal-trazabilidad` (Authorization Code + PKCE S256)
  - Cliente SAML Zabbix: `zabbix-web` (NameID `unspecified`, atributo `username`, sin *client scope* `role_list`)
- **Respaldos externos (Azure Blob):** cuenta `stnexobackups`, contenedor privado `backups-trazabilidad`, cadena cifrada en `vault_blob_connection_string`.

## Documentación de Referencia

- **ADRs:** [`ADR-01`](docs/adr/ADR-01-aprovisionamiento.md) · [`ADR-02`](docs/adr/ADR-02-configuracion.md) · [`ADR-03`](docs/adr/ADR-03-almacenamiento-correo.md) · [`ADR-04`](docs/adr/ADR-04-nube-publica.md) · [`ADR-05`](docs/adr/ADR-05-contenedores.md)
- **Runbooks:** [`Xalapa y Orquestación (Integrante A)`](docs/runbook/Runbook-NEXO-Integrante-A.md) · [`Coatepec y Correo/NAS (Integrante B)`](docs/runbook/Runbook-NEXO-Integrante-B.md) · [`Restauración PostgreSQL`](docs/runbook/restauracion-postgresql.md) · [`Windows, Zabbix y Nube (Integrante C)`](docs/runbook/Runbook-NEXO-Integrante-C.md)
- **Arquitectura, ficha y evidencias:** [`Diagrama de Arquitectura`](docs/diagramas/arquitectura-nexo.md) · [`Ficha Técnica As-Built`](docs/ficha-tecnica-as-built.md) · [`Informe de Rendimiento U2`](docs/informes/Informe-Rendimiento-U2.md) · [`Evidencia de Cierre Azure`](docs/evidencias/cierre-azure.md) · [`Declaración de Fuentes e IA`](docs/declaracion-fuentes-ia.md)