# NEXO como Código — Grupo Sierra Verde Agroindustrial

Infraestructura como Código (IaC) y gestión de configuración reproducible para operar las cuatro sedes corporativas, el portal en la nube y el respaldo externo de **Grupo Sierra Verde Agroindustrial**.

## Arquitectura y Topología (`nexo-net: 10.10.0.0/16` + WireGuard `10.10.99.0/24`)

```mermaid
flowchart TB
    CTL[ctl-nexo01<br/>Nodo de Control Ansible] -->|SSH + Ansible| XAL
    CTL -->|SSH + Ansible| COA
    CTL -->|WinRM / Ansible| COR
    CTL -->|SSH + Ansible| HUA
    CTL -->|SSH + Ansible| CLD

    subgraph NEXO["Red Interna nexo-net (10.10.0.0/16) — Dominio sierraverde.test"]
        XAL["xal-id01 (10.10.10.10)<br/>Xalapa — Corporativo<br/>BIND9 | OpenLDAP | Keycloak 26 HTTPS"]
        COA["coa-sto01 (10.10.20.10)<br/>Coatepec<br/>Postfix/Dovecot/Roundcube | NAS NFS/SMB"]
        COR["cor-win01 (10.10.30.10)<br/>Córdoba<br/>Windows Server 2025 | Unidad N:"]
        HUA["hua-mon01 (10.10.40.10 / WG 10.10.99.1)<br/>Huatusco<br/>Zabbix 7.2 (SAML) | Alertas SMTP | Respaldos PG"]
    end

    subgraph AZURE["Nube Pública — Microsoft Azure (OpenTofu)"]
        CLD["cld-app01 (WG 10.10.99.2)<br/>Portal de Trazabilidad Flask (OIDC + PKCE)"]
        BLOB["Azure Blob Storage<br/>stnexobackups / backups-trazabilidad"]
    end

    HUA <==>|Túnel WireGuard 10.10.99.0/24| CLD
    HUA -->|pg_dump + sync cifrado| BLOB
    HUA -->|Copia local NFS| COA
    COA & COR & HUA & CLD -.->|DNS 53 / LDAP 389 / OIDC-SAML 443| XAL
```

## Tabla de Direccionamiento

| Nodo / Recurso | Sede | IP (`nexo-net` / WG) | FQDN / Alias | Servicios Principales | Responsable |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `ctl-nexo01` | Control | Red interna | `ctl-nexo01` | Nodo de control Ansible, `ldap-utils`, `pre-commit` y `gitleaks` | Integrante A |
| `xal-id01` | Xalapa (Corporativo) | `10.10.10.10` | `ns1`, `auth`, `ldap.sierraverde.test` | BIND9, OpenLDAP, Keycloak 26 + PostgreSQL + Nginx HTTPS | Integrante A |
| `coa-sto01` | Coatepec | `10.10.20.10` | `mail`, `nas.sierraverde.test` | Postfix, Dovecot, Roundcube, NAS (NFS/Samba) | Integrante B |
| `cor-win01` | Córdoba | `10.10.30.10` | `cor-win01.sierraverde.test` | Windows Server 2025, unidad `N:`, agente Zabbix | Integrante B / C |
| `hua-mon01` | Huatusco | `10.10.40.10` / `10.10.99.1` | `zabbix.sierraverde.test` | Zabbix 7.2 (SAML 2.0), WireGuard hub, alertas SMTP, respaldo PG | Integrante C / B |
| `cld-app01` | Nube (Azure) | `10.10.99.2` (WG) | `portal.sierraverde.test` | Portal Flask de Trazabilidad (OIDC + PKCE), agente Zabbix | Integrante C |
| `stnexobackups` | Nube (Azure) | HTTPS TLS 1.2 | Contenedor `backups-trazabilidad` | Almacenamiento privado de respaldos de PostgreSQL | Integrante C / B |

## Estructura del Repositorio

```text
nexo-como-codigo/
├── Makefile                            # Orquestación unificada (up, configure, test, lint, destroy)
├── ansible/
│   ├── ansible.cfg
│   ├── inventory/hosts.ini
│   ├── group_vars/
│   │   ├── all/vault.yml               # Secretos cifrados (AES-256)
│   │   └── cloud/vars.yml              # Overrides DNS y Zabbix para Azure
│   ├── roles/
│   │   ├── common/                     # DNS interno, Chrony NTP, TZ y paquetes base
│   │   ├── xalapa_iam/                 # BIND9, OpenLDAP, Keycloak (realm, OIDC y SAML)
│   │   ├── coatepec_storage/           # NAS NFS y Samba
│   │   ├── coatepec_mail/              # Postfix, Dovecot y Roundcube
│   │   ├── cordoba_win/                # Windows Server 2025 y mapeo de NAS
│   │   ├── huatusco_mon/               # Zabbix 7.2, SAML, alertas SMTP, WireGuard e iptables
│   │   ├── cloud_portal/               # Portal Flask OIDC + PKCE y peer WireGuard
│   │   ├── zabbix_agent/               # Agente Zabbix en nodos Linux y Windows
│   │   └── backup_trazabilidad/        # Respaldo automático PG (NAS + Azure Blob) y restauración
│   ├── site.yml                        # Playbook maestro (Fases 1 a 7)
│   └── restore_trazabilidad.yml        # Playbook de restauración de PostgreSQL
├── infra/
│   ├── local/Vagrantfile               # VMs del laboratorio en VirtualBox
│   └── cloud/                          # OpenTofu en Azure (main.tf, storage.tf, variables.tf, outputs.tf)
├── docs/
│   ├── adr/                            # Decisiones de arquitectura (ADR-01 a ADR-04)
│   ├── diagramas/                      # Diagrama de arquitectura y red
│   ├── informes/                       # Informe de rendimiento (U2)
│   └── runbook/                        # Runbooks por sede y restauración de PostgreSQL
└── tests/
    ├── smoke_tests.sh                  # Validación E2E de Xalapa (DNS, LDAP, Keycloak)
    └── smoke_tests_coatepec.sh         # Validación E2E de Coatepec (Correo y NAS)
```

## Requisitos Previos

- **Equipo anfitrión:** VirtualBox, Vagrant y GNU Make (Git Bash / Linux).
- **Nube pública:** OpenTofu (`tofu`) y sesión autenticada en Azure CLI (`az login`).
- **Nodo de control (`ctl-nexo01`):** Ansible con colecciones `community.general` y `community.docker`, `ldap-utils`, `pre-commit` y `gitleaks`.
- **Clave del Vault:** Archivo `~/.nexo_vault_pass` fuera del repositorio con permisos `chmod 600`.
- **Acceso a Keycloak desde el equipo anfitrión (Linux):** el Vagrantfile ya reenvía Keycloak como `127.0.0.1:8443` (guest 443), pero el puerto 443 del host no se liga, así que los navegadores usan `https://auth.sierraverde.test:8443` (con `127.0.0.1 auth.sierraverde.test` en `/etc/hosts`). Para usar `https://auth.sierraverde.test` sin puerto, redirigir 443→8443 en el host (no se puede codificar en Vagrantfile/Ansible, es del sistema operativo anfitrión):
  ```bash
  sudo iptables -t nat -A OUTPUT -p tcp -d 127.0.0.1 --dport 443 -j REDIRECT --to-port 8443
  ```
  La regla se pierde al reiniciar el host si no se persiste (por ejemplo, con `iptables-persistent`); en Windows el equivalente es `netsh`.

## Despliegue y Operación con `Makefile`

El `Makefile` detecta automáticamente si se ejecuta desde el anfitrión (vía `ssh $(CTL_SSH)`, por defecto `ctl-nexo01`) o dentro de `ctl-nexo01`:

| Comando | Acción |
| :--- | :--- |
| `make help` | Muestra el resumen de comandos disponibles |
| `make up` | Flujo completo: `provision-local` + `provision-cloud` + `configure` + `test` |
| `make provision-local` | Levanta las VMs del laboratorio en VirtualBox con `vagrant up` |
| `make provision-cloud` | Aprovisiona la VM y el Storage Account en Azure con `tofu init` y `tofu apply` |
| `make configure` | Ejecuta `ansible-playbook site.yml` (Fases 1 a 7, idempotente) |
| `make test` | Corre `tests/smoke_tests.sh` y `tests/smoke_tests_coatepec.sh` |
| `make lint` | Valida `--syntax-check` de Ansible y ejecuta `pre-commit` con `gitleaks` |
| `make destroy` | Elimina los recursos en Azure (`tofu destroy`) y destruye las VMs locales (`vagrant destroy -f`) |

### Validación de idempotencia y restauración de respaldos

```bash
# Segunda corrida de configuración: debe finalizar con changed=0 y failed=0
make configure

# Restauración de emergencia de la BD de trazabilidad (ver Runbook de B)
cd ~/nexo-como-codigo/ansible
ansible-playbook restore_trazabilidad.yml --vault-password-file ~/.nexo_vault_pass
```

## Tiempos de Ejecución

Mediciones obtenidas en una construcción completa desde un entorno vacío (`main` + hotfix de Zabbix 7.2, 9 de diciembre de 2026):

| Etapa | Comando | Tiempo medido | Resultado verificado |
| :--- | :--- | :--- | :--- |
| Aprovisionamiento local | `make provision-local` | 9m 52s | 4 VMs arriba (Debian 13 y Windows Server 2025), sin error de FQDN |
| Aprovisionamiento nube | `make provision-cloud` | 1m 41s | 10 recursos creados en Azure (VM, VNet, NSG, IP pública y Storage Account) |
| Configuración inicial | `make configure` (1ª corrida) | 9m 32s | `failed=0` en los 5 nodos; servicios integrados (OIDC, SAML, WireGuard, SMTP, NAS/Blob) |
| Validación de idempotencia | `make configure` (2ª corrida) | 5m 01s | Convergencia estable (3 verificaciones/descargas benignas sin deriva de estado) |
| Pruebas y auditoría | `make test && make lint` | 14s | Xalapa 10/10, Coatepec 16/16, sintaxis Ansible y `gitleaks` aprobados |
| **Total construcción limpia** | Ciclo completo (1ª corrida + test) | **21m 19s** | Infraestructura híbrida operativa con los 5 hosts en verde en Zabbix |
| Destrucción limpia (Azure) | `tofu destroy` | 2m 44s | 10 recursos destruidos, 0 recursos activos en Azure (ver `docs/evidencias/cierre-azure.md`) |

> **Nota de reproducibilidad:** Antes de ejecutar `make configure` tras un nuevo `make provision-cloud`, actualizar `cloud_public_ip` en `ansible/group_vars/all/vars.yml` y `vault_blob_connection_string` en `ansible/group_vars/all/vault.yml` con las salidas generadas por OpenTofu.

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

- **ADRs:** [`ADR-01`](docs/adr/ADR-01-aprovisionamiento.md) · [`ADR-02`](docs/adr/ADR-02-configuracion.md) · [`ADR-03`](docs/adr/ADR-03-almacenamiento-correo.md) · [`ADR-04`](docs/adr/ADR-04-nube-publica.md)
- **Runbooks:** [`Xalapa y Orquestación (Integrante A)`](docs/runbook/Runbook-NEXO-Integrante-A.md) · [`Restauración PostgreSQL (Integrante B)`](docs/runbook/restauracion-postgresql.md) · [`Windows, Zabbix y Nube (Integrante C)`](docs/runbook/Runbook-NEXO-Integrante-C.md)
- **Diagrama e informes:** [`Arquitectura de Red`](docs/diagramas/arquitectura-nexo.md) · [`Informe de Rendimiento U2`](docs/informes/Informe-Rendimiento-U2.md)
