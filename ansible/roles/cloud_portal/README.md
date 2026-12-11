# Rol `cloud_portal` — Portal de Trazabilidad y VPN en Azure (`cld-app01`)

Configura la VM en Azure (`cld-app01`, aprovisionada con OpenTofu en `infra/cloud/`): portal Flask + PostgreSQL 16 + Nginx HTTPS en contenedores Docker, autenticación OIDC + PKCE contra Keycloak (`auth.sierraverde.test`) y túnel WireGuard hacia Huatusco (`hua-mon01`).

## Qué instala y configura

- **Docker Engine y Docker Compose v2** desde los repositorios oficiales de Debian 13 (`docker.io` y `docker-compose`), añadiendo el usuario de despliegue al grupo `docker`.
- **WireGuard (`wg0`):** escucha en `51820/UDP` con IP de túnel `10.10.99.2/24` y peer hacia `hua-mon01` (`10.10.99.1/32` y `10.10.0.0/16`). El intercambio de llaves públicas se realiza automáticamente desde `ansible/site.yml` (Fases 4a, 5 y 5b).
- **Stack en `/opt/portal/docker-compose.yml`** (permisos `0600`):
  - `db`: `postgres:16-alpine`, BD `trazabilidad`, volumen `pgdata`, *healthcheck* `pg_isready` y datos iniciales (`seed.sql`). Puerto `5432` restringido al túnel `10.10.99.0/24` por UFW y cerrado en el NSG de Azure.
  - `portal`: aplicación Flask + Gunicorn (`files/portal/`), protegida con **OIDC + PKCE** contra el realm `sierraverde` de Keycloak (`portal-trazabilidad`). Expone `GET /health`, `GET /api/lotes` y `POST /api/lotes` (requiere sesión autenticada).
  - `nginx`: `nginx:alpine`, redirige `80 -> 443` y sirve TLS con certificado autofirmado (`/opt/portal/certs/portal.crt`).
- **Firewall UFW:** abre `80/tcp`, `443/tcp` y `51820/udp`; restringe `5432/tcp` exclusivamente a `10.10.99.0/24`.

## Variables relevantes

- **En `ansible/group_vars/all/vars.yml`:** `cloud_public_ip` (IP pública de `tofu output`, consumida por `ansible/host_vars/cld-app01.yml`).
- **En `ansible/group_vars/cloud/vars.yml`:** overrides de `dns_server_ip: "8.8.8.8"` y `zabbix_server_ip: "10.10.99.1"` (para monitorear `cld-app01` por el túnel WireGuard en Fase 6).
- **En `ansible/group_vars/all/vault.yml`:** `vault_db_trazabilidad_pass` y `vault_portal_secret_key`.

## Ejecución (desde `ctl-nexo01`)

```bash
cd ~/nexo-como-codigo/ansible

# Despliegue integrado con intercambio automático de llaves WireGuard (recomendado)
ansible-playbook site.yml --limit cloud --vault-password-file ~/.nexo_vault_pass

# O playbook aislado de pruebas del rol
ansible-playbook test-cloud-portal.yml --vault-password-file ~/.nexo_vault_pass
```

## Verificación e idempotencia

- Una segunda corrida termina con `failed=0` y sin regenerar llaves ni certificados existentes.
- Comprobación rápida:
  ```bash
  CLOUD_IP=$(awk -F'"' '/^cloud_public_ip:/ {print $2}' group_vars/all/vars.yml)
  curl -sk "https://${CLOUD_IP}/health"
  ansible cld-app01 -b -m shell -a "wg show && docker compose -f /opt/portal/docker-compose.yml ps" --vault-password-file ~/.nexo_vault_pass
  ```