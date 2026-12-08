# Rol cloud_portal — Portal de trazabilidad en la nube (cld-app01)

Portal de trazabilidad de Grupo Sierra Verde en la VM de Azure
(`cld-app01`): Flask + Postgres en contenedores Docker, Nginx como
reverse proxy con HTTPS (certificado autofirmado) y túnel WireGuard al
laboratorio. La VM se crea con OpenTofu (`infra/cloud/`); este rol la
configura.

## Qué instala y configura

- **Docker** desde los repositorios de Debian 13 (trixie): paquetes
  `docker.io` (26.1.5) y `docker-compose` (2.26.1), igual que en
  `huatusco_mon`. El usuario de Ansible queda en el grupo `docker`.
- **WireGuard** (servidor): escucha en `51820/UDP`, interfaz `wg0` con
  IP de túnel `10.10.99.2/24`. Las llaves se generan una sola vez en la
  VM (la privada nunca sale de ahí). El laboratorio inicia la conexión
  porque está detrás de NAT y no tiene IP pública; la nube no lleva
  `Endpoint` en el peer.
- **Stack del portal** en `/opt/portal/docker-compose.yml` (modo 0600,
  la contraseña de la BD va dentro):
  - `db`: postgres:16-alpine, BD `trazabilidad`, volumen `pgdata`,
    healthcheck `pg_isready`, `seed.sql` con 3 lotes de ejemplo (solo
    en el primer arranque). El `5432` se publica para que el laboratorio
    lo alcance por el túnel, pero el NSG de Azure no lo abre a internet
    y ufw lo limita a `10.10.99.0/24`.
  - `portal`: imagen construida desde `files/portal/` (Flask +
    gunicorn, puerto 8000 interno), `DATABASE_URL` desde el Vault.
  - `nginx`: nginx:alpine, `80` redirige a `443`, `443` con el
    certificado autofirmado y proxy al portal.
- **Certificado autofirmado** (`/opt/portal/certs/portal.crt`, CN
  `cld-app01`, 365 días): sin dominio público no hay Let's Encrypt; el
  navegador avisa del certificado y `curl`/k6 usan `-k`.
- **Firewall**: si `ufw` está instalado, abre `80/tcp`, `443/tcp` y
  `51820/udp`, y el `5432` solo desde `10.10.99.0/24`.

## Variables de Vault

| Variable | Estado |
| --- | --- |
| `vault_db_trazabilidad_pass` | **Ya existe** en el Vault (la puso el Integrante C). El rol falla con un mensaje claro si no existe o sigue en marcador (`definir_pass...`). Es la contraseña del usuario `portal` en Postgres (la usan el portal y la BD). |

## Variables del rol (defaults/main.yml)

| Variable | Valor por defecto | Nota |
| --- | --- | --- |
| `cloud_wg_lab_public_key` | `""` (vacía) | Llave pública de WireGuard de `hua-mon01`. Mientras esté vacía el rol no escribe el peer y avisa; al pasarla y re-correr, el túnel se completa. Se pasa con `-e` o en el inventario, nunca en el repo. |
| `cloud_portal_cert_cn` | `cld-app01` | CN del certificado autofirmado. |
| `cloud_wg_address` | `10.10.99.2/24` | IP de túnel de la nube. |
| `cloud_wg_lab_ip` | `10.10.99.1` | IP de túnel de `hua-mon01`. |

## Ejecución (desde el ctl)

Requisitos previos: la VM creada con OpenTofu y el host dado de alta
en el inventario (`ansible/inventory/hosts.ini`, grupo `[cloud]`,
`ansible_host` = IP pública de `tofu output`, `ansible_user=azureuser`):

```ini
[cloud]
cld-app01 ansible_host=<IP pública> ansible_user=azureuser ansible_ssh_private_key_file=~/.ssh/id_ed25519
```

Primera corrida (sin la llave del laboratorio, el túnel queda
pendiente pero el portal sí sube):

```bash
cd ~/nexo-como-codigo/ansible
ansible-playbook site.yml --limit cloud --vault-password-file ~/.nexo_vault_pass
```

O con el playbook de prueba (sin tocar `site.yml`):

```bash
ansible-playbook test-cloud-portal.yml --vault-password-file ~/.nexo_vault_pass
```

Segunda corrida para probar idempotencia (debe dar `changed=0, failed=0`).

## Completar el túnel (intercambio de llaves)

1. En la nube, el rol muestra la llave pública en el resumen. También
   se ve con `wg show wg0 public-key` (o `cat /etc/wireguard/publickey`).
2. En `hua-mon01`, instalar WireGuard y crear `/etc/wireguard/wg0.conf`:

```ini
[Interface]
PrivateKey = <llave privada de hua-mon01>
Address = 10.10.99.1/24

[Peer]
PublicKey = <llave pública de cld-app01>
Endpoint = <IP pública de cld-app01>:51820
AllowedIPs = 10.10.99.2/32
PersistentKeepalive = 25
```

(`PersistentKeepalive` mantiene abierto el NAT del laboratorio.)
Luego `systemctl enable --now wg-quick@wg0` y comprobar con
`wg show` y `ping 10.10.99.2`.
3. Pasar la llave pública de `hua-mon01` al rol y re-correrlo:

```bash
ansible-playbook test-cloud-portal.yml --vault-password-file ~/.nexo_vault_pass \
  -e cloud_wg_lab_public_key="<llave pública de hua-mon01>"
```

4. Desde el laboratorio, comprobar el portal por el túnel:
   `curl -k https://10.10.99.2/health` y `curl -k https://10.10.99.2/api/lotes`.

Nota: los demás hosts del laboratorio llegan a `10.10.99.2` por
`hua-mon01`; hace falta una ruta a `10.10.99.0/24` vía `10.10.40.10`
en el gateway del laboratorio (o en cada host).

## Cómo lo incluye el playbook

En `site.yml`, Fase 4a (Nube), dentro de `roles:`:

```yaml
- name: Desplegar portal y VPN en la nube
  ansible.builtin.include_role:
    name: cloud_portal
```

## Idempotencia

Segunda corrida `changed=0`: las llaves y el certificado solo se
generan si no existen (`creates`), `apt` no reinstala, el compose solo
cambia si cambia el archivo renderizado, `docker_compose_v2` con
`pull: missing` no vuelve a descargar, y las reglas de ufw se saltan
si ya existen (`changed_when` solo cuando dice `Rule added`). Si cambia
el código del portal, la imagen se reconstruye antes de levantar el
stack.

## Pendientes y pasos manuales

- **Túnel**: completar el intercambio de llaves (arriba). Sin la llave
  del laboratorio, el portal funciona por internet pero el túnel no.
- **Let's Encrypt**: cuando el equipo tenga un dominio público, poner
  el dominio en el CN y cambiar el certificado por uno de certbot; hoy
  es autofirmado y el navegador avisa.
- **Agente Zabbix en cld-app01**: el rol `zabbix_agent` se puede
  aplicar después (con el host en el inventario) para monitorear la VM
  desde `hua-mon01` por el túnel.
- **Respaldo de la BD (Integrante B)**: el endpoint es
  `10.10.99.2:5432`, BD `trazabilidad`, usuario `portal` (contraseña en
  el Vault, `vault_db_trazabilidad_pass`), solo por el túnel.

## Solución de problemas

- El portal no responde: `docker ps` y `docker compose -f
  /opt/portal/docker-compose.yml logs portal db nginx` en la VM.
- `wg show` vacío o sin peer: falta la llave del laboratorio (ver
  arriba); el peer solo se escribe cuando `cloud_wg_lab_public_key`
  tiene valor.
- El navegador avisa del certificado: es el autofirmado, normal sin
  dominio. Con `curl` usar `-k`.
- La API devuelve 500: revisar que la BD esté sana (`docker exec
  <contenedor-db> pg_isready`) y que `DATABASE_URL` tenga la
  contraseña correcta (re-correr el rol tras cambiar el Vault).
