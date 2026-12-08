# Rol zabbix_agent — Agente Zabbix 2 para hosts Linux (Debian 13)

Rol compartido de Integrante C: instala y configura el agente Zabbix 2 en
los hosts Linux del laboratorio para que se monitoreen desde el servidor
Zabbix de Huatusco (`hua-mon01`, 10.10.40.10). Lo incluyen los playbooks de
Xalapa (A) y Coatepec (B) en sus fases. El agente se auto-registra solo:
la acción `Auto-registro NEXO Linux` lo pone en el grupo `Linux servers`
con la plantilla `Linux by Zabbix agent` (el hostname no termina en `-win`).

## Qué instala y configura

- **Repositorio oficial de Zabbix 7.2** para Debian 13 (trixie): descarga
  el paquete `zabbix-release` desde `repo.zabbix.com` y lo instala, con lo
  que `apt` ya ve el paquete `zabbix-agent2` 7.2 (misma versión que el
  servidor y que el agente de `cor-win01`).
- **Zabbix agent 2** (`zabbix-agent2`): servicio habilitado e iniciado.
- **Configuración** en `/etc/zabbix/zabbix_agent2.conf` (mismo patrón que
  `cordoba_win`, con `lineinfile` para no tocar los valores por defecto
  del paquete): `Server` y `ServerActive` a `10.10.40.10`, `Hostname` al
  nombre del host en el inventario. Los cambios reinician el agente.
- **Firewall**: si `ufw` está instalado, abre el puerto `10050/tcp` (si no
  hay `ufw`, no hace nada; los chequeos activos del agente salen por el
  `10051` del servidor y no necesitan el puerto abierto).

## Variables

| Variable | Valor por defecto | Nota |
| --- | --- | --- |
| `zabbix_version` | `"7.2"` | Debe coincidir con el servidor. |
| `zabbix_release_deb_url` | URL del `zabbix-release` 7.2 para Debian 13 | Repositorio oficial. |
| `zabbix_agent_conf` | `/etc/zabbix/zabbix_agent2.conf` | Ruta en Debian. |
| `zabbix_agent_hostname` | `{{ inventory_hostname }}` | Nombre con el que se auto-registra. |
| `zabbix_agent_listen_port` | `10050` | Igual que en `cor-win01`. |
| `zabbix_server_ip` | (global, `group_vars/all/vars.yml`) | `10.10.40.10`, no se redefine aquí. |

El rol no necesita secretos, así que no toca el Vault.

## Cómo lo incluyen A y B

En su fase de `site.yml`, dentro de `roles:`:

```yaml
- name: Instalar agente Zabbix (rol compartido de C)
  ansible.builtin.include_role:
    name: zabbix_agent
```

O como rol directo en la lista de `roles:` del play. No hace falta pasar
variables: el hostname sale del inventario y el servidor de la variable
global `zabbix_server_ip`.

## Prueba (desde el ctl)

El archivo `test-zabbix-agent.yml` (junto al rol) aplica el rol al grupo
`coatepec` para probarlo contra `coa-sto01`:

```bash
cd ~/nexo-como-codigo/ansible
ansible-playbook test-zabbix-agent.yml --vault-password-file ~/.nexo_vault_pass
```

Segunda corrida para probar idempotencia (debe dar `changed=0, failed=0`).
Verificar en la UI (Data collection → Hosts) que `coa-sto01` aparezca
habilitado y en verde en ~2 min. Contra otro host:

```bash
ansible-playbook test-zabbix-agent.yml --limit xal-id01 --vault-password-file ~/.nexo_vault_pass
```

## Idempotencia

Segunda corrida `changed=0`: `apt` no reinstala, `lineinfile` no reescribe
lo que ya está, el servicio ya está activo y el `ufw allow` detecta la
regla existente (`changed_when` solo cuando dice `Rule added`).

## Solución de problemas

- El agente no aparece en la UI: verificar en el host que `ServerActive`
  apunte a `10.10.40.10` (`grep -E '^(Server|ServerActive|Hostname)=' /etc/zabbix/zabbix_agent2.conf`)
  y que el servicio esté activo (`systemctl status zabbix-agent2`). El
  auto-registro se reintenta cada 120 s.
- El host aparece pero en rojo (ZBX): el servidor no puede conectar al
  puerto `10050` del host; revisar que el agente esté corriendo y que no
  haya un firewall bloqueándolo.
- `apt` no encuentra `zabbix-agent2`: el paquete `zabbix-release` no se
  instaló o el `apt update` falló; revisar la salida de la tarea
  `Instalar el repositorio oficial de Zabbix`.
