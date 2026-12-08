# Rol huatusco_mon — Sede Huatusco (hua-mon01)

Monitoreo central del laboratorio NEXO: Zabbix Server + Web + base de datos
PostgreSQL en contenedores Docker, auto-registro de los agentes, montaje NFS
del NAS de Coatepec y runner de pruebas de carga (k6).

## Qué instala y configura

- **Docker** desde los repositorios de Debian 13 (trixie): paquetes
  `docker.io` (26.1.5) y `docker-compose` (2.26.1). El paquete
  `docker-compose` de Debian instala el plugin en
  `/usr/libexec/docker/cli-plugins/`, así que `docker compose` funciona sin
  el repositorio de Docker. El usuario de Ansible queda en el grupo `docker`.
- **Stack Zabbix 7.2** en `/opt/zabbix/docker-compose.yml` (modo 0600, la
  contraseña de la BD va dentro):
  - `zabbix-db`: postgres:16-alpine, volumen nombrado `zabbix-db-data`,
    healthcheck `pg_isready`.
  - `zabbix-server`: zabbix/zabbix-server-pgsql:alpine-7.2-latest, puerto
    10051, healthcheck con `nc -z localhost 10051`.
  - `zabbix-web`: zabbix/zabbix-web-nginx-pgsql:alpine-7.2-latest, puerto
    8080, `PHP_TZ: America/Mexico_City`, healthcheck con `wget --spider`.
  - `zabbix-agent2`: zabbix/zabbix-agent2:alpine-7.2-latest, puerto 10050,
    hostname `hua-mon01`, activo contra `zabbix-server`, metadata `linux`.
- **Auto-registro por API** (solo `ansible.builtin.uri`, sin colecciones
  extra): dos acciones de eventos `autoregistration` (eventsource 2):
  - `Auto-registro NEXO Linux`: host cuyo nombre NO termina en `-win*` →
    grupo `Linux servers` + plantilla `Linux by Zabbix agent`.
  - `Auto-registro NEXO Windows`: host cuyo nombre termina en `-win*`
    (cor-win01) → grupo `Windows servers` + plantilla
    `Windows by Zabbix agent`.
  - Ambas quitan al host del grupo `Discovered hosts` (donde Zabbix lo pone
    por defecto). Los IDs de grupos y plantillas se resuelven por nombre en
    cada corrida, nunca van fijos.
- **Medio SMTP** con el correo de Coatepec (`mail.sierraverde.test`, cuenta
  `zabbix@sierraverde.test`): solo se configura si
  `vault_smtp_zabbix_pass` ya tiene el valor real; mientras siga el
  marcador, el rol no falla y lo marca pendiente en el resumen.
- **Montaje NFS** persistente de `10.10.20.10:/srv/nas/compartido` en
  `/srv/nas/compartido` (requiere `nfs-common` y la colección
  `ansible.posix` en el ctl).
- **k6** desde su repositorio apt oficial (`dl.k6.io/deb`, llave en
  `/usr/share/keyrings/k6-archive-keyring.gpg`) y un script de humo en
  `/opt/zabbix/k6/portal-smoke.js`.

## Variables de Vault

| Variable | Estado |
| --- | --- |
| `vault_zabbix_db_pass` | **NUEVA, PENDIENTE.** El rol falla con un mensaje claro si no existe o sigue en marcador. Agregarla con `ansible-vault edit group_vars/all/vault.yml --vault-password-file ~/.nexo_vault_pass`. Es la contraseña del usuario `zabbix` en PostgreSQL (la usan el servidor, la web y la BD). |
| `vault_smtp_zabbix_pass` | Sigue en marcador (`definir_pass_smtp`): el Integrante B aún no pone la real. El rol tolera el marcador y marca el SMTP como pendiente; cuando B la ponga, re-correr el rol lo configura. |

## Ejecución (desde el ctl)

```bash
cd ~/nexo-como-codigo/ansible
ansible-playbook site.yml --limit huatusco --vault-password-file ~/.nexo_vault_pass
```

Segunda corrida para probar idempotencia (debe dar `changed=0, failed=0`):

```bash
ansible-playbook site.yml --limit huatusco --vault-password-file ~/.nexo_vault_pass
```

Requisitos previos en el ctl (verificar antes de la primera corrida):

```bash
ansible-galaxy collection list | grep -E 'community.docker|ansible.posix'
ansible-galaxy collection install ansible.posix   # solo si falta
ansible hua-mon01 -m ping
```

La web queda en http://10.10.40.10:8080 (usuario `Admin`, contraseña de
fábrica `zabbix`).

## Pendientes y pasos manuales

- **Cambiar la contraseña del Admin** en la UI tras el primer inicio
  (la de fábrica es pública). Si se cambia, agregar
  `vault_zabbix_admin_pass` al Vault para que el auto-registro
  siga funcionando en las siguientes corridas.
- **Medio SMTP**: cuando B ponga la contraseña real, re-correr el rol. La
  asignación del medio al usuario Admin y la acción de alerta
  (disparador → correo) se hacen en la UI.
- **Prueba de carga del portal (U2)**: el script de humo apunta por
  defecto a la web de Zabbix (único HTTP vivo hoy). Cuando el portal esté
  desplegado: `K6_TARGET_URL=http://10.10.99.2/ k6 run
  /opt/zabbix/k6/portal-smoke.js`.
- **RAM**: hua-mon01 tiene 1.9 GiB en total. El stack va ajustado a la baja
  (Postgres `shared_buffers=64M`, servidor con 3 pollers y cachés de
  8–16M, web con `ZBX_MEMORYLIMIT=128M`). Si la web se siente lenta o hay
  más hosts, subir la RAM de la VM a 4 GiB en el Vagrantfile.

## Idempotencia

Segunda corrida `changed=0`: el compose solo cambia si cambia el archivo
renderizado, `docker_compose_v2` con `pull: missing` no vuelve a descargar,
las acciones de auto-registro se crean solo si `action.get` no las
encuentra, y las comprobaciones finales no cambian nada.

## Solución de problemas

- `docker compose version` falla: revisar que `docker-compose` esté
  instalado (`apt list --installed | grep docker`).
- La web tarda: la primera inicialización de la BD toma 1–2 min; el rol
  reintenta 30 veces cada 10 s. Ver logs con
  `docker compose -f /opt/zabbix/docker-compose.yml logs -f`.
- Un agente no se auto-registra: verificar en el agente que `ServerActive`
  apunte a 10.10.40.10 y que su hostname no choque con otro; en la UI:
  Alertas → Acciones → Autoregistro. El auto-registro se reintenta cada
  120 s.
