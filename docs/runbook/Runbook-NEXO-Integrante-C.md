# Runbook — Recuperación de Windows, Zabbix y nube (NEXO como Código)

- **Fecha:** 6 de diciembre de 2026 (actualizado: 11 de diciembre de 2026)
- **Responsable:** Khristian Pommier Gómez (Integrante C)
- **Ámbito:** Córdoba (`cor-win01`), Huatusco (`hua-mon01`, Zabbix) y nube (`cld-app01`, portal de trazabilidad).
- **Nodo de control:** `ctl-nexo01` (`10.10.10.5`). Repo: `~/nexo-como-codigo`. Contraseña del Vault: `~/.nexo_vault_pass` (nunca en el repo).

## Matriz de Detección y RTO (Objetivos de Recuperación)

| Escenario de falla | Detección en monitoreo / pruebas | Mecanismo de recuperación (solo código) | RTO objetivo / medido |
| :--- | :--- | :--- | :--- |
| Caída del agente Zabbix o unidad `N:` en `cor-win01` | Zabbix (`cor-win01` en rojo) / `net use` (`Unavailable`) | `ansible-playbook site.yml --limit cordoba` o `Start-ScheduledTask -TaskName NexoMountNAS` | 2 – 4 min |
| Caída de contenedores Zabbix 7.2 en `hua-mon01` | `curl http://10.10.40.10:8080` / `docker compose ps` | `ansible-playbook site.yml --limit huatusco` (BD persistida en volumen) | 2 – 4 min |
| Caída del túnel WireGuard (`10.10.99.0/24`) | Zabbix (`cld-app01` sin datos) / `wg show` sin *handshake* | `wg-quick up wg0` o `ansible-playbook site.yml --limit cloud,huatusco` | 1 – 3 min |
| Caída de contenedores del Portal Flask en `cld-app01` | Zabbix / `curl -sk https://<cloud_public_ip>/health` | `ansible-playbook site.yml --limit cloud` | 2 – 4 min |
| Destrucción total del despliegue en Azure (`cld-app01` + BD) | Zabbix (`cld-app01` unreachable) + fallo HTTPS | `make provision-cloud` + actualizar `cloud_public_ip` + `site.yml --limit cloud,huatusco` + `restore_trazabilidad.yml` | 6 – 10 min (`1m 41s` aprovisionamiento + config + restore) |
| Destrucción total de VM local (`hua-mon01` o `cor-win01`) | Alerta Zabbix (*host unavailable*) + notificación SMTP | `vagrant destroy -f <vm> && vagrant up <vm>` + `site.yml --limit <sede>` | 6 – 12 min (Windows requiere ~6–8 min de primer arranque) |

## 1. Resumen de la arquitectura

| Host | IP | Sistema | Servicios | Puertos |
| :--- | :--- | :--- | :--- | :--- |
| `ctl-nexo01` | `10.10.10.5` | Debian 13 (control) | Ansible, OpenTofu, Azure CLI, `pre-commit` | 22 (SSH) |
| `cor-win01` | `10.10.30.10` | Windows Server 2025 | Zabbix Agent 2, unidad `N:` (`NexoMountNAS`), DNS interno | 10050, 5985 (WinRM) |
| `hua-mon01` | `10.10.40.10` / `10.10.99.1` (WG) | Debian 13 | Zabbix 7.2 en contenedores, WireGuard hub, NFS, respaldos PG | 8080 (web, NAT host `8080`), 10051, 10050 |
| `cld-app01` | `<cloud_public_ip>` / `10.20.1.4` (Azure) / `10.10.99.2` (WG) | Debian 13 | Portal Flask + Postgres 16 + Nginx, WireGuard, Zabbix Agent | 443, 80, 22, 51820/UDP |
| `coa-sto01` | `10.10.20.10` | Debian 12 | NAS (RAID 1, Samba/NFS), correo (Postfix/Dovecot/OpenDKIM) | 25, 143, 445, 2049, 8891 |

- **DNS interno:** `sierraverde.test` en `10.10.10.10` (`xal-id01`, Integrante A).
- **IP pública de la nube:** centralizada en `cloud_public_ip` dentro de `ansible/group_vars/all/vars.yml` (consumida por `ansible/host_vars/cld-app01.yml`, `xalapa_iam` y `huatusco_mon`).
- **Zabbix:** servidor en `hua-mon01`; los 5 nodos (`xal-id01`, `coa-sto01`, `cor-win01`, `hua-mon01` y `cld-app01`) se registran y monitorean mediante acciones de auto-registro (`Alerts → Actions → Autoregistration actions`).
- **Túnel WireGuard:** `hua-mon01` (`10.10.99.1`) ↔ `cld-app01` (`10.10.99.2`); PostgreSQL `5432` solo es accesible por el túnel y permanece cerrado a internet.
- **Portal:** `https://<cloud_public_ip>` (certificado autofirmado). API: `GET /api/lotes`, `POST /api/lotes` (requiere sesión OIDC) y `GET /health`.

## 2. Verificación rápida (salud del sistema)

Desde `ctl-nexo01`, en `~/nexo-como-codigo/ansible`:

```bash
# Ansible alcanza a todos los hosts Linux y Windows
ansible linux -m ping --vault-password-file ~/.nexo_vault_pass
ansible windows -m ansible.windows.win_ping --vault-password-file ~/.nexo_vault_pass

# Zabbix web responde
curl -s -o /dev/null -w "%{http_code}\n" http://10.10.40.10:8080

# Portal responde por HTTPS (tomando cloud_public_ip desde vars.yml)
CLOUD_IP=$(awk -F'"' '/^cloud_public_ip:/ {print $2}' group_vars/all/vars.yml)
curl -sk "https://${CLOUD_IP}/health"
curl -sk "https://${CLOUD_IP}/api/lotes" | head -c 300

# Túnel WireGuard (desde hua-mon01)
ansible hua-mon01 -m shell -a "wg show && ping -c 3 10.10.99.2" -b --vault-password-file ~/.nexo_vault_pass

# Contenedores de Zabbix (en hua-mon01) y del portal (en cld-app01)
ansible hua-mon01 -m shell -a "docker compose -f /opt/zabbix/docker-compose.yml ps" -b --vault-password-file ~/.nexo_vault_pass
ansible cld-app01 -m shell -a "docker compose -f /opt/portal/docker-compose.yml ps" -b --vault-password-file ~/.nexo_vault_pass
```

Si todo responde, no hay nada que recuperar. Si algo falla, sigue la sección del componente.

## 3. Córdoba — `cor-win01` (Windows Server 2025)

### 3.1 El agente Zabbix no reporta (host en rojo o sin datos en la UI)

1. En la UI de Zabbix (`Data collection → Hosts`), revisa si `cor-win01` está habilitado y con ZBX en verde.
2. Desde `ctl-nexo01`, prueba WinRM:
   ```bash
   ansible cor-win01 -m ansible.windows.win_ping --vault-password-file ~/.nexo_vault_pass
   ```
   Si falla, revisa que la VM esté encendida en VirtualBox y conectada a la red interna `nexo-net`.
3. En la consola de `cor-win01` (PowerShell como Administrador):
   ```powershell
   Get-Service Zabbix* | Format-Table Name, Status, StartType
   Restart-Service "Zabbix Agent 2"
   Test-NetConnection 10.10.40.10 -Port 10051
   Get-NetFirewallRule -DisplayName "*Zabbix*" | Format-Table DisplayName, Enabled
   ```
4. Si el servicio no arranca, revisa `C:\Program Files\Zabbix Agent 2\zabbix_agent2.log` y verifica que `zabbix_agent2.conf` tenga `Server=10.10.40.10` y `ServerActive=10.10.40.10`.
5. Si no se corrige, reaplica el rol (idempotente):
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit cordoba --vault-password-file ~/.nexo_vault_pass
   ```

### 3.2 La unidad `N:` (NAS de Coatepec) no aparece o muestra `Unavailable`

1. En la consola interactiva de `cor-win01`:
   ```powershell
   cmdkey /list
   net use
   Get-PSDrive N
   ```
2. **Reconexión automática tras reinicio:** el rol `cordoba_win` despliega `C:\ProgramData\nexo\mount-nas.ps1` (con permisos NTFS restringidos) y registra la tarea programada `NexoMountNAS` al inicio de sesión interactivo (`AtLogOn`), donde el almacén de credenciales (DPAPI) sí está desbloqueado para ejecutar `cmdkey` y `net use /persistent:yes`.
3. Si `N:` aparece como `Unavailable` en una sesión ya abierta, dispara la tarea programada desde PowerShell o reaplica el rol desde `ctl-nexo01`:
   ```powershell
   Start-ScheduledTask -TaskName NexoMountNAS
   Start-Sleep -Seconds 3
   net use
   dir N:\
   ```
   ```bash
   # Desde ctl-nexo01 (si falta la tarea o cambió vault_nas_smb_pass)
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit cordoba --vault-password-file ~/.nexo_vault_pass
   ```
4. Verifica también que `coa-sto01` (`10.10.20.10`) esté encendido y responda en el puerto SMB `445`:
   ```powershell
   Test-NetConnection 10.10.20.10 -Port 445
   ```

### 3.3 WinRM no responde

1. En la consola de `cor-win01`:
   ```powershell
   winrm quickconfig -q
   Get-Service WinRM
   Test-NetConnection 10.10.30.10 -Port 5985
   ```
2. Revisa que la IP fija siga en `10.10.30.10` (la tarjeta interna `Ethernet 2` no debe quedar en APIPA `169.254.x.x`):
   ```powershell
   Get-NetIPAddress -InterfaceAlias "Ethernet 2" | Format-Table IPAddress, PrefixLength
   ```
   Si perdió la IP estática, vuelve a fijarla:
   ```powershell
   netsh interface ip set address name="Ethernet 2" static 10.10.30.10 255.255.0.0
   ```

### 3.4 `Zabbix Agent 2` detenido (`Stopped`) o reconstrucción de `cor-win01`

El rol `cordoba_win` configura en el Service Control Manager de Windows la política de autorrecuperación para `Zabbix Agent 2` (`failure_reset_period_sec: 86400`, `failure_actions_on_non_crash_failure: true` y reintentos `restart` a los `10 s`, `30 s` y `60 s`) para tolerar caídas bajo picos de CPU durante el arranque inicial.

1. Verificar política de recuperación y estado del servicio desde `ctl-nexo01`:
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible cor-win01 -m ansible.windows.win_shell -a 'sc.exe qfailure "Zabbix Agent 2"; Get-Service "Zabbix Agent 2" | Format-Table Name,Status,StartType -AutoSize' --vault-password-file ~/.nexo_vault_pass
   ```
2. Reconstrucción completa de `cor-win01` desde cero (purga ARP automática incluida):
   ```bash
   # En el anfitrión (infra/local/)
   vagrant destroy -f cor-win01 && vagrant up cor-win01

   # En ctl-nexo01
   cd ~/nexo-como-codigo
   make sync-config LIMIT=cor-win01
   ```

## 4. Huatusco — `hua-mon01` (Zabbix 7.2 en contenedores)

### 4.1 La UI de Zabbix no carga (`http://10.10.40.10:8080` / `http://127.0.0.1:8080`)

1. Desde `ctl-nexo01`, revisa los contenedores:
   ```bash
   ansible hua-mon01 -m shell -a "docker compose -f /opt/zabbix/docker-compose.yml ps" -b --vault-password-file ~/.nexo_vault_pass
   ```
2. Si alguno está caído o en reinicio, levántalos:
   ```bash
   ansible hua-mon01 -m shell -a "docker compose -f /opt/zabbix/docker-compose.yml up -d" -b --vault-password-file ~/.nexo_vault_pass
   ```
3. Revisa los logs del contenedor que falle (`zabbix-server`, `zabbix-web-nginx-pgsql`, `postgres` o `zabbix-agent2`):
   ```bash
   ansible hua-mon01 -m shell -a "docker compose -f /opt/zabbix/docker-compose.yml logs --tail 50 zabbix-server" -b --vault-password-file ~/.nexo_vault_pass
   ```
4. Si la BD no arranca, revisa espacio en disco y volúmenes:
   ```bash
   ansible hua-mon01 -m shell -a "df -h /opt/zabbix && docker volume ls | grep zabbix" -b --vault-password-file ~/.nexo_vault_pass
   ```
5. Si el stack no se recupera, reaplica el rol (recrea contenedores sin borrar el volumen de la BD):
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit huatusco --vault-password-file ~/.nexo_vault_pass
   ```
6. **Acceso desde el equipo anfitrión:** el reenvío NAT `guest: 8080 -> host: 8080` ya está declarado en `infra/local/Vagrantfile`, por lo que al encender `hua-mon01` la UI queda disponible en `http://127.0.0.1:8080`. (Si algún proceso local ocupa el puerto `8080`, libéralo antes de iniciar la VM.)

### 4.2 Los hosts no se auto-registran

1. En la UI (`Alerts → Actions → Autoregistration actions`), verifica que estén habilitadas (`Enabled`) las acciones para Linux y Windows.
2. Si faltan, reaplica el rol (las crea por API de Zabbix 7.2 usando cabecera `Authorization: Bearer`):
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit huatusco --vault-password-file ~/.nexo_vault_pass
   ```
3. Comprueba que el agente apunte al servidor correcto:
   - **Linux local (`xal-id01`, `coa-sto01`):** `Server=10.10.40.10` y `ServerActive=10.10.40.10` en `/etc/zabbix/zabbix_agent2.conf`.
   - **Nube (`cld-app01`):** `Server=10.10.99.1` y `ServerActive=10.10.99.1` (por el túnel WireGuard, definido en `ansible/group_vars/cloud/vars.yml`).
   - **Windows (`cor-win01`):** `Server=10.10.40.10` y `ServerActive=10.10.40.10` en `C:\Program Files\Zabbix Agent 2\zabbix_agent2.conf`.

### 4.3 El montaje NFS (`/srv/nas/compartido`) se perdió

```bash
ansible hua-mon01 -m shell -a "mount | grep nas; ls -la /srv/nas/compartido" -b --vault-password-file ~/.nexo_vault_pass
```

Si no está montado, reaplica `site.yml --limit huatusco` o monta manualmente verificando que `coa-sto01` esté encendido:

```bash
ansible hua-mon01 -m shell -a "mount -t nfs 10.10.20.10:/srv/nas/compartido /srv/nas/compartido" -b --vault-password-file ~/.nexo_vault_pass
```

### 4.4 Acceso a Keycloak (`auth.sierraverde.test`) desde el equipo anfitrión

Esta configuración corresponde al **sistema operativo anfitrión** para que el navegador resuelva el flujo SSO (OIDC del portal y SAML de Zabbix) contra Keycloak. El reenvío NAT `guest: 443 -> host: 8443` ya está declarado en `infra/local/Vagrantfile` (sobrevive a reinicios y reconstrucciones).

1. **Archivo `hosts` del anfitrión** (`/etc/hosts` en Linux o `C:\Windows\System32\drivers\etc\hosts` en Windows):
   ```text
   127.0.0.1 auth.sierraverde.test
   ```
2. **Redirección local `443 -> 8443`:**
   - **En Windows (PowerShell como Administrador — persiste tras reinicios):**
     ```powershell
     netsh interface portproxy add v4tov4 listenaddress=127.0.0.1 listenport=443 connectaddress=127.0.0.1 connectport=8443
     netsh interface portproxy show all
     ```
   - **En Linux (no persiste tras reinicios sin `iptables-persistent`):**
     ```bash
     sudo iptables -t nat -A OUTPUT -p tcp -d 127.0.0.1 --dport 443 -j REDIRECT --to-port 8443
     ```
3. Si Keycloak no responde, verifica que Nginx escuche en `443` dentro de `xal-id01`:
   ```bash
   ansible xalapa -m shell -a "ss -ltn | grep -E ':(80|443)'" -b --vault-password-file ~/.nexo_vault_pass
   ```
   Si falta el puerto `443`, recarga Nginx con `systemctl reload nginx`.
4. Verifica desde el anfitrión:
   ```bash
   curl -sk https://auth.sierraverde.test:8443/realms/sierraverde/.well-known/openid-configuration | head -c 300
   curl -sk https://auth.sierraverde.test/realms/sierraverde/.well-known/openid-configuration | head -c 300
   ```

## 5. Nube — `cld-app01` (portal de trazabilidad)

### 5.1 El portal no responde por HTTPS

1. Desde `ctl-nexo01`, revisa los contenedores:
   ```bash
   ansible cld-app01 -m shell -a "docker compose -f /opt/portal/docker-compose.yml ps" -b --vault-password-file ~/.nexo_vault_pass
   ```
2. Si alguno está caído, levántalos:
   ```bash
   ansible cld-app01 -m shell -a "docker compose -f /opt/portal/docker-compose.yml up -d" -b --vault-password-file ~/.nexo_vault_pass
   ```
3. Revisa los logs (`portal`, `db` o `nginx`):
   ```bash
   ansible cld-app01 -m shell -a "docker compose -f /opt/portal/docker-compose.yml logs --tail 50 portal" -b --vault-password-file ~/.nexo_vault_pass
   ```
4. Si el portal no se recupera, reaplica el playbook maestro sobre `cloud` (lee automáticamente la llave pública de WireGuard desde `hua-mon01`):
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit cloud --vault-password-file ~/.nexo_vault_pass
   ```

### 5.2 La VM no responde por SSH ni por HTTPS

1. Revisa el estado en Azure:
   ```bash
   az vm show -g rg-nexo -n cld-app01 -d --query "{estado:powerState, ip:publicIps}" -o tsv
   az vm list -g rg-nexo -d -o table
   ```
2. Si está apagada o desasignada (`VM deallocated`), enciéndela:
   ```bash
   az vm start -g rg-nexo -n cld-app01
   ```
   *(Para pausar el cobro de cómputo sin destruir recursos ni perder la IP estática, usa `az vm deallocate -g rg-nexo -n cld-app01`.)*
3. Si SSH falla pero la VM está encendida, revisa el NSG (`22/TCP`) y confirma la IP pública:
   ```bash
   cd ~/nexo-como-codigo/infra/cloud && tofu output
   ```
   Si la IP cambió tras recrear la infraestructura, actualízala **únicamente** en `cloud_public_ip` dentro de `ansible/group_vars/all/vars.yml` (y renueva `vault_blob_connection_string` en `ansible/group_vars/all/vault.yml` si también se recreó el Storage Account).
4. Si la VM está dañada, recréala con OpenTofu (conservando la IP pública estática si no se destruye `pip-cld-app01`):
   ```bash
   cd ~/nexo-como-codigo/infra/cloud
   tofu destroy -target=azurerm_linux_virtual_machine.cld
   tofu apply
   ```
   Luego ejecuta `ansible-playbook site.yml --limit cloud --vault-password-file ~/.nexo_vault_pass`.

### 5.3 El túnel WireGuard está caído

1. Revisa el estado en ambos extremos:
   ```bash
   ansible hua-mon01 -m shell -a "wg show" -b --vault-password-file ~/.nexo_vault_pass
   ansible cld-app01 -m shell -a "wg show" -b --vault-password-file ~/.nexo_vault_pass
   ```
   Debe aparecer un `latest handshake` reciente (menor a 3 minutos).
2. Reinicia WireGuard en Huatusco (inicia el túnel desde detrás de NAT):
   ```bash
   ansible hua-mon01 -m shell -a "wg-quick down wg0; wg-quick up wg0; wg show" -b --vault-password-file ~/.nexo_vault_pass
   ```
3. Si sigue sin handshake, verifica que `51820/UDP` esté abierto en `nsg-cld-app01` y que el `Endpoint` de `/etc/wireguard/wg0.conf` en `hua-mon01` coincida con `cloud_public_ip:51820`.
4. Comprueba conectividad y acceso a PostgreSQL por el túnel:
   ```bash
   ansible hua-mon01 -m shell -a "ping -c 3 10.10.99.2 && bash -c '(echo > /dev/tcp/10.10.99.2/5432) && echo Postgres-5432-alcanzable'" -b --vault-password-file ~/.nexo_vault_pass
   ```
5. Si se regeneraron las llaves en alguno de los dos extremos, reaplica `site.yml` sobre `cloud` y `huatusco` para sincronizar automáticamente ambos peers.

### 5.4 Destrucción de la nube (fin del proyecto)

Al terminar el proyecto, destruye toda la infraestructura en Azure para detener los costos:

```bash
cd ~/nexo-como-codigo/infra/cloud
tofu destroy
```

Guarda la salida como evidencia (ver `docs/evidencias/cierre-azure.md`). El crédito de Azure for Students (100 USD, expira 06/12/2027) no se renueva.

## 6. Recuperación total (todo caído)

Si varios componentes fallan a la vez, levanta primero las VMs locales en el anfitrión y luego ejecuta la orquestación completa desde `ctl-nexo01`:

```bash
# En el anfitrión (dentro de infra/local/)
vagrant up
vagrant status

# En ctl-nexo01 (si Azure ya está aprovisionado; usa `make deploy-all` si también reconstruyes Azure)
cd ~/nexo-como-codigo
make sync-config
```

`make sync-config` purga `known_hosts` y la caché ARP local (`10.10.x.10`), inyecta de forma efímera `cloud_public_ip` y `vault_blob_connection_string` desde `tofu output`, y resincroniza automáticamente las llaves de WireGuard entre `hua-mon01` y `cld-app01` (validado tras destruir y recrear `hua-mon01` en `28m 49s` con `failed=0`, `unreachable=0` y 5/5 hosts en verde en Zabbix). Todos los roles de `site.yml` (Fases 1 a 7) son idempotentes; una segunda corrida valida la convergencia sin deriva. Para pruebas aisladas de roles existen también `test-cloud-portal.yml` y `test-zabbix-agent.yml`.

## 7. Respaldo y restauración

- **Zabbix (BD):** vive en un volumen Docker en `hua-mon01` (`/opt/zabbix`). Antes de cambios mayores, respalda el volumen:
  ```bash
  ansible hua-mon01 -m shell -a "docker compose -f /opt/zabbix/docker-compose.yml stop zabbix-server && docker run --rm -v zabbix_postgres_data:/data -v /tmp:/backup alpine tar czf /backup/zabbix-db-$(date +%F).tar.gz -C /data . && docker compose -f /opt/zabbix/docker-compose.yml start zabbix-server" -b --vault-password-file ~/.nexo_vault_pass
  ```
- **Portal (BD `trazabilidad`):** respaldada automáticamente cada día a las `01:30` hrs desde `hua-mon01` (`/usr/local/bin/nexo-pg-backup.sh`, Fase 7) por el túnel WireGuard (`10.10.99.2:5432`) hacia doble destino: NAS en Coatepec (`/srv/nas/compartido/backups-trazabilidad/`) y Azure Blob (`stnexobackups/backups-trazabilidad`). Ver `docs/runbook/restauracion-postgresql.md`.
- **Código:** todo el proyecto vive en GitHub (`TilinTactico/nexo-como-codigo`).

## 8. Contactos y escalamiento

| Área | Responsable | Notas |
| :--- | :--- | :--- |
| Xalapa (LDAP, Keycloak, DNS, rol `common`, `Makefile`) | Jesús Onofre Rodríguez Cortés (Integrante A) | DNS `sierraverde.test`, SSO OIDC/SAML y pruebas `smoke_tests.sh` |
| Coatepec (correo, RAID 1/NAS, respaldos PG) | Yazmín Rodríguez Salazar (Integrante B) | Postfix/Dovecot/OpenDKIM, `vault_smtp_zabbix_pass`, `backup_trazabilidad` y `restore_trazabilidad.yml` |
| Córdoba, Huatusco y nube | Khristian Pommier Gómez (Integrante C) | Windows Server (`cor-win01`), Zabbix 7.2 (`hua-mon01`), WireGuard y Azure (`cld-app01`) |
| Curso | Dr. Juan Carlos Jiménez Márquez | Administración Avanzada de Servicios |

---
Firmado: Khristian Pommier Gómez, Integrante C.