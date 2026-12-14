# Rol `huatusco_mon` — Sede Huatusco (`hua-mon01`)

Monitoreo centralizado y enlace VPN del laboratorio NEXO: Zabbix 7.2 en contenedores Docker con SSO SAML 2.0, auto-registro por API, alertas SMTP hacia Coatepec, hub WireGuard (`10.10.99.1`), montaje NFS del NAS y runner de pruebas de carga `k6`.

## Qué instala y configura

- **Docker y Docker Compose v2** desde Debian 13 (`docker.io` y `docker-compose`).
- **Stack Zabbix 7.2** en `/opt/zabbix/docker-compose.yml` (permisos `0600`):
  - `zabbix-db`: `postgres:16-alpine` con volumen persistente y *healthcheck* `pg_isready`.
  - `zabbix-server`: `zabbix/zabbix-server-pgsql:alpine-7.2-latest` (puerto `10051`).
  - `zabbix-web`: `zabbix/zabbix-web-nginx-pgsql:alpine-7.2-latest` (puerto `8080`, reenviado en `Vagrantfile` a `http://127.0.0.1:8080`, `PHP_TZ: America/Mexico_City`).
  - `zabbix-agent2`: `zabbix/zabbix-agent2:alpine-7.2-latest` (puerto `10050`, registrado vía DNS interno `zabbix-agent2` con `useip: 0` para tolerar reinicios de contenedores).
- **Configuración declarativa por API JSON-RPC (`Authorization: Bearer`):**
  - Rotación automática de la contraseña de `Admin` usando `user.update` con `current_passwd` (`vault_zabbix_admin_pass`).
  - Acciones de auto-registro (`Auto-registro NEXO Linux` y `Auto-registro NEXO Windows`).
  - Integración **SAML 2.0** con Keycloak (`auth.sierraverde.test`, cliente `zabbix-web` y certificado IdP `/opt/zabbix/certs/idp.crt`).
  - Medio de alertas **SMTP** contra `mail.sierraverde.test` (`zabbix@sierraverde.test`, credencial en `vault_smtp_zabbix_pass`).
- **WireGuard hub (`wg0`, `10.10.99.1/24`):** inicia y mantiene el túnel hacia `cld-app01` (`cloud_public_ip:51820`) con enrutamiento hacia `10.10.0.0/16`, permitiendo monitoreo Zabbix y respaldos PostgreSQL por `10.10.99.2:5432`.
- **Montaje NFS resiliente y persistente:** `10.10.20.10:/srv/nas/compartido` en `/srv/nas/compartido` con opciones no bloqueantes (`soft,timeo=30,retrans=2,_netdev,nofail`) y tareas previas de autorrecuperación que detectan montajes `hard` u obsoletos (`Stale file handle` / `ESTALE`) y ejecutan `umount -f` / `umount -f -l` antes de remontar (consumido por el rol `backup_trazabilidad` en Fase 7).
- **k6:** cliente instalado desde su repositorio oficial junto al script `/opt/zabbix/k6/portal-smoke.js`.

## Variables de Vault requeridas (`ansible/group_vars/all/vault.yml`)

| Variable | Uso |
| :--- | :--- |
| `vault_zabbix_db_pass` | Contraseña de PostgreSQL para Zabbix |
| `vault_zabbix_admin_pass` | Contraseña rotada del usuario `Admin` en Zabbix 7.2 |
| `vault_smtp_zabbix_pass` | Credencial SMTP de `zabbix@sierraverde.test` en Coatepec |

## Ejecución y pruebas (desde `ctl-nexo01`)

```bash
cd ~/nexo-como-codigo/ansible

# Aplicar solo Huatusco (incluye lectura automática de llave WG de cld-app01)
ansible-playbook site.yml --limit huatusco --vault-password-file ~/.nexo_vault_pass

# Prueba de carga con k6 contra el portal en Azure
CLOUD_IP=$(awk -F'"' '/^cloud_public_ip:/ {print $2}' group_vars/all/vars.yml)
ansible hua-mon01 -b -m shell -a "K6_TARGET_URL=https://${CLOUD_IP} k6 run --insecure-skip-tls-verify /opt/zabbix/k6/portal-smoke.js" --vault-password-file ~/.nexo_vault_pass
```

## Solución de problemas

- **Contenedores o BD lenta al primer arranque:** `docker compose -f /opt/zabbix/docker-compose.yml logs -f` (el rol reintenta hasta que la API responda).
- **Host no aparece en Zabbix:** confirmar que `ServerActive` en el agente apunte a `10.10.40.10` (nodos locales) o `10.10.99.1` (`cld-app01` por WireGuard); el auto-registro reintenta cada 120 s.
- **Acceso desde el anfitrión:** abrir `http://127.0.0.1:8080` (regla NAT declarada en `infra/local/Vagrantfile`; liberar el puerto `8080` local si algún proceso lo ocupa).
- **Caída o reconstrucción de `coa-sto01` (NFS):** gracias al modo `soft` y a la comprobación previa de salud del punto de montaje, basta ejecutar `make sync-config` (o `make sync-config LIMIT=hua-mon01`) para liberar automáticamente cualquier *handle* obsoleto y remontar el NAS sin bloquear `Gathering Facts`.
