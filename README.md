# NEXO como Código — Grupo Sierra Verde Agroindustrial

Infraestructura como Código (IaC) y gestión de configuración reproducible para interconectar las cuatro sedes corporativas y el portal en la nube de **Grupo Sierra Verde Agroindustrial**.

## Arquitectura y Topología (`nexo-net: 10.10.0.0/16`)

```mermaid
flowchart TB
    CTL[ctl-nexo01<br/>Nodo de Control Ansible] -->|SSH + Ansible| XAL
    CTL -->|SSH + Ansible| COA
    CTL -->|WinRM / Ansible| COR
    CTL -->|SSH + Ansible| HUA
    CTL -->|SSH + Ansible| CLD

    subgraph NEXO["Red Interna nexo-net (10.10.0.0/16) — Dominio sierraverde.test"]
        XAL["xal-id01 (10.10.10.10)<br/>Xalapa — Corporativo<br/>BIND9 | OpenLDAP | Keycloak HTTPS"]
        COA["coa-sto01 (10.10.20.10)<br/>Coatepec<br/>Correo SMTP/IMAP | NAS"]
        COR["cor-win01 (10.10.30.10)<br/>Córdoba<br/>Windows Server 2025"]
        HUA["hua-mon01 (10.10.40.10)<br/>Huatusco<br/>Monitoreo Zabbix"]
        CLD["cld-app01 (10.10.99.2)<br/>Nube<br/>Portal de Trazabilidad"]
    end

    COA & COR & HUA & CLD -.->|DNS 53 / LDAP 389 / OIDC 443| XAL
```

## Tabla de Direccionamiento

| Nodo | Sede | IP (`nexo-net`) | FQDN / Alias DNS | Servicios Principales | Responsable |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `xal-id01` | Xalapa (Corporativo) | `10.10.10.10` | `ns1`, `auth`, `ldap.sierraverde.test` | BIND9, OpenLDAP, Keycloak 26 + PostgreSQL + Nginx HTTPS | Integrante A |
| `coa-sto01` | Coatepec | `10.10.20.10` | `mail`, `nas.sierraverde.test` | Servidor de Correo y NAS | Integrante B |
| `cor-win01` | Córdoba | `10.10.30.10` | `cor-win01.sierraverde.test` | Windows Server 2025 | Integrante B / C |
| `hua-mon01` | Huatusco | `10.10.40.10` | `zabbix.sierraverde.test` | Monitoreo Zabbix y Alertas | Integrante C |
| `cld-app01` | Nube | `10.10.99.2` | `portal.sierraverde.test` | Portal de Trazabilidad (OIDC) | Integrante C |

## Estructura del Repositorio

```text
nexo-como-codigo/
├── ansible/
│   ├── ansible.cfg
│   ├── inventory/hosts.ini
│   ├── group_vars/all/vault.yml        # Secretos cifrados (AES-256)
│   ├── roles/
│   │   ├── xalapa_iam/                 # BIND9, OpenLDAP, Keycloak + Federación
│   │   └── common/                     # DNS interno, Chrony NTP, TZ y utilidades
│   └── site.yml                        # Playbook maestro por fases
├── docs/adr/
│   └── ADR-02-configuracion.md
├── infra/local/Vagrantfile             # Definición de VMs en VirtualBox
└── tests/
    └── smoke_tests.sh                  # Validación automatizada E2E
```

## Despliegue Rápido (Sede Xalapa y Base Común)

### 1. Requisitos previos
- VirtualBox y Vagrant en el equipo anfitrión.
- Nodo de control `ctl-nexo01` con Ansible, colecciones `community.general` y `community.docker`, `pre-commit` y `gitleaks`.
- Archivo de clave maestra del Vault fuera del repositorio (`chmod 600 ~/.nexo_vault_pass`).

### 2. Levantar la VM y aprovisionar
```bash
# En el host (Windows / Linux)
cd infra/local
vagrant up xal-id01
```

```bash
# En el nodo de control ctl-nexo01
cd ~/nexo-como-codigo/ansible
ansible xalapa -m ping --vault-password-file ~/.nexo_vault_pass
ansible-playbook site.yml --limit xalapa --vault-password-file ~/.nexo_vault_pass
```

### 3. Validar idempotencia y ejecutar pruebas de humo
```bash
# Segunda ejecución: debe finalizar con changed=0 y failed=0
ansible-playbook site.yml --limit xalapa --vault-password-file ~/.nexo_vault_pass

# Pruebas automatizadas DNS + LDAP + Keycloak SSO (10/10)
cd ~/nexo-como-codigo
./tests/smoke_tests.sh
```

## Convenciones para el Equipo

- **Seguridad:** Nunca guardar contraseñas en texto plano. Editar secretos exclusivamente con:
  ```bash
  EDITOR=nano ansible-vault edit ansible/group_vars/all/vault.yml --vault-password-file ~/.nexo_vault_pass
  ```
- **Datos para integración de otras sedes:**
  - **DNS interno:** `10.10.10.10` (`sierraverde.test`)
  - **LDAP Base DN:** `dc=sierraverde,dc=test` (`ldap://10.10.10.10:389`)
  - **Keycloak OIDC Discovery:** `https://auth.sierraverde.test/realms/sierraverde/.well-known/openid-configuration`
  - **Cliente OIDC del Portal:** `portal-trazabilidad`