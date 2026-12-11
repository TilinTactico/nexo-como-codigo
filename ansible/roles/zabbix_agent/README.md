# Rol `zabbix_agent` — Agente Zabbix 2 para nodos Linux (Debian 12 y 13)

Instala y configura `zabbix-agent2` (versión 7.2) en los nodos Linux administrados del laboratorio y la nube para que se auto-registren en el servidor Zabbix de Huatusco (`hua-mon01`). En `ansible/site.yml` se ejecuta en la **Fase 6** sobre `xalapa:coatepec:cloud` (Windows Server en Córdoba configura su agente dentro del rol `cordoba_win`).

## Qué instala y configura

- **Repositorio oficial de Zabbix 7.2** acorde a la versión de Debian del host (`bookworm` en `xal-id01`/`coa-sto01` y `trixie` en `cld-app01`).
- **Servicio `zabbix-agent2`** habilitado y en ejecución.
- **Archivo `/etc/zabbix/zabbix_agent2.conf`:** configura `Server`, `ServerActive` (`{{ zabbix_server_ip }}`) y `Hostname` (`{{ inventory_hostname }}`) con `lineinfile` y reinicia el servicio mediante *handler* solo ante cambios.
- **Firewall UFW:** abre `10050/tcp` si `ufw` está instalado.

## Variables

| Variable | Origen / Valor | Nota |
| :--- | :--- | :--- |
| `zabbix_version` | `"7.2"` | Alineada con el servidor en `hua-mon01` |
| `zabbix_agent_conf` | `/etc/zabbix/zabbix_agent2.conf` | Configuración principal del agente |
| `zabbix_agent_hostname` | `{{ inventory_hostname }}` | Nombre de auto-registro en Zabbix |
| `zabbix_agent_listen_port` | `10050` | Puerto de chequeos pasivos |
| `zabbix_server_ip` | `10.10.40.10` (`group_vars/all/vars.yml`) | Sobreescrita a `10.10.99.1` en `group_vars/cloud/vars.yml` para `cld-app01` vía WireGuard |

Este rol no requiere secretos de Ansible Vault.

## Ejecución (desde `ctl-nexo01`)

```bash
cd ~/nexo-como-codigo/ansible

# Corrida completa de Fase 6 (Xalapa, Coatepec y Nube)
ansible-playbook site.yml --limit xalapa:coatepec:cloud --vault-password-file ~/.nexo_vault_pass

# Prueba aislada con el playbook dedicado
ansible-playbook test-zabbix-agent.yml --vault-password-file ~/.nexo_vault_pass
```

## Verificación

- En `http://127.0.0.1:8080` (`Data collection → Hosts`), `xal-id01`, `coa-sto01` y `cld-app01` aparecen habilitados con estado **ZBX en verde**.
- En el nodo destino: `systemctl is-active zabbix-agent2` y `grep -E '^(Server|ServerActive|Hostname)=' /etc/zabbix/zabbix_agent2.conf`.