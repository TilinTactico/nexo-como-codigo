# Runbook — Recuperación de Windows, Zabbix y nube (NEXO como Código)

- **Fecha:** 6 de diciembre de 2026
- **Responsable:** Khristian Pommier Gómez (Integrante C)
- **Ámbito:** Córdoba (`cor-win01`), Huatusco (`hua-mon01`, Zabbix) y nube (`cld-app01`, portal de trazabilidad).
- **Nodo de control:** `ctl-nexo01` (10.10.0.10). Repo: `~/nexo-como-codigo`. Contraseña del Vault: `~/.nexo_vault_pass` (nunca en el repo).

## 1. Resumen de la arquitectura

| Host | IP | Sistema | Servicios | Puertos |
|---|---|---|---|---|
| `ctl-nexo01` | 10.10.0.10 | Debian (control) | Ansible, Vagrant, Azure CLI, OpenTofu | 22 (SSH) |
| `cor-win01` | 10.10.30.10 | Windows Server 2025 | Zabbix agent 2, unidad N: (NAS), DNS interno | 10050, 5985 (WinRM) |
| `hua-mon01` | 10.10.40.10 | Debian 13 | Zabbix 7.2 en contenedores, NFS, k6 | 8080 (web), 10051, 10050 |
| `cld-app01` | 20.25.253.143 (pública) / 10.20.1.4 (Azure) / 10.10.99.2 (túnel) | Debian 13 | Portal Flask + Postgres + Nginx, WireGuard | 443, 80, 22, 51820/UDP |
| `coa-sto01` | 10.10.20.10 | Debian 12 | NAS (Samba/NFS), correo | 445, 2049 |

- **DNS interno:** `sierraverde.test` en `10.10.10.10` (Xalapa, Integrante A).
- **Zabbix:** servidor en `hua-mon01`; `cor-win01` y `hua-mon01` se auto-registran (acciones de auto-registro en la UI, Alerts → Actions → Autoregistration actions).
- **Túnel WireGuard:** `hua-mon01` (10.10.99.1) ↔ `cld-app01` (10.10.99.2); Postgres `5432` solo por el túnel, no se abre a internet.
- **Portal:** https://20.25.253.143 (certificado autofirmado; el navegador avisa, es normal). API: `GET /api/lotes`, `POST /api/lotes`, `GET /health`.

## 2. Verificación rápida (salud del sistema)

Desde el `ctl`, en `~/nexo-como-codigo/ansible`:

```bash
# Ansible alcanza a todos los hosts
ansible all -m ping --vault-password-file ~/.nexo_vault_pass

# Zabbix web responde
curl -s -o /dev/null -w "%{http_code}\n" http://10.10.40.10:8080

# Portal responde por HTTPS (con -k por el certificado autofirmado)
curl -sk https://20.25.253.143/health
curl -sk https://20.25.253.143/api/lotes | head -c 300

# Túnel WireGuard (desde hua-mon01)
ansible hua-mon01 -m shell -a "wg show && ping -c 3 10.10.99.2" -b --vault-password-file ~/.nexo_vault_pass

# Contenedores de Zabbix (en hua-mon01) y del portal (en cld-app01)
ansible hua-mon01 -m shell -a "docker compose -f /opt/zabbix/docker-compose.yml ps" -b --vault-password-file ~/.nexo_vault_pass
ansible cld-app01 -m shell -a "docker compose -f /opt/portal/docker-compose.yml ps" -b --vault-password-file ~/.nexo_vault_pass
```

Si todo responde, no hay nada que recuperar. Si algo falla, sigue la sección del componente.

## 3. Córdoba — `cor-win01` (Windows Server 2025)

### 3.1 El agente Zabbix no reporta (host en rojo o sin datos en la UI)

1. En la UI de Zabbix (Data collection → Hosts), revisa si `cor-win01` está habilitado y con ZBX en verde.
2. Desde el `ctl`, prueba WinRM:
   ```bash
   ansible cor-win01 -m win_ping --vault-password-file ~/.nexo_vault_pass
   ```
   Si falla, revisa que la VM esté encendida en VirtualBox y que la red interna (`nexo-net`) esté conectada.
3. En la consola de `cor-win01` (PowerShell como Administrador):
   ```powershell
   Get-Service Zabbix* | Format-Table Name, Status, StartType
   Restart-Service "Zabbix Agent 2"
   Test-NetConnection 10.10.40.10 -Port 10051
   Get-NetFirewallRule -DisplayName "*Zabbix*" | Format-Table DisplayName, Enabled
   ```
4. Si el servicio no arranca, revisa `C:\Program Files\Zabbix Agent 2\zabbix_agent2.log` y que `zabbix_agent2.conf` tenga `Server=10.10.40.10` y `ServerActive=10.10.40.10`.
5. Si nada de eso lo arregla, re-corre el rol (idempotente, no borra nada):
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --vault-password-file ~/.nexo_vault_pass --tags cordoba
   ```
   (Si `site.yml` no acepta el tag, corre el playbook completo; los demás roles son idempotentes.)

### 3.2 La unidad N: (NAS de Coatepec) no aparece

1. En la consola de `cor-win01`:
   ```powershell
   net use
   Get-PSDrive N
   ```
2. Si no está, vuelve a montarla (la contraseña está en el Vault como `vault_nas_smb_pass`; no la pegues en el chat):
   ```powershell
   net use N: \\10.10.20.10\compartido /user:nasuser "<contraseña_del_Vault>" /persistent:yes
   ```
3. Verifica que `coa-sto01` (10.10.20.10) esté encendido y que Samba responda:
   ```bash
   ansible coa-sto01 -m ping --vault-password-file ~/.nexo_vault_pass
   ```
4. **Ojo: `/persistent:yes` por sí solo NO hace que N: se reconecte tras un reinicio.** El mapeo persistente necesita la credencial de `nasuser` al iniciar sesión, y el almacén de credenciales de Windows no se puede llenar desde WinRM (`cmdkey` y `win_credential` por WinRM fallan porque el almacén no se desbloquea en esa sesión). Si tras reiniciar `net use` muestra N: como `Unavailable` (también pasa cuando cambia la contraseña de `nasuser` en el Vault), corrígelo en la consola interactiva de `cor-win01`:
   ```powershell
   cmdkey /delete:10.10.20.10
   net use N: /delete
   ```
   Verifica la contraseña del Vault (`vault_nas_smb_pass`) en el Bloc de notas y reconecta pegándola desde ahí (no la teclees, para no errar un carácter):
   ```powershell
   net use N: \\10.10.20.10\compartido /user:nasuser /persistent:yes
   ```
   Reinicia la VM y comprueba con `net use` y `dir N:` que la unidad lista (vacía si el recurso compartido no tiene archivos). Verificado tras el cambio de contraseén de la PR #13: N: sobrevive al reinicio.

### 3.3 WinRM no responde

1. En la consola de `cor-win01`:
   ```powershell
   winrm quickconfig -q
   Get-Service WinRM
   Test-NetConnection 10.10.30.10 -Port 5985
   ```
2. Revisa que la IP fija siga en `10.10.30.10` (la tarjeta interna `Ethernet 2` no debe estar en DHCP):
   ```powershell
   Get-NetIPAddress -InterfaceAlias "Ethernet 2" | Format-Table IPAddress, PrefixLength
   ```
   Si está en DHCP (169.254.x.x), vuelve a fijarla:
   ```powershell
   netsh interface ip set address name="Ethernet 2" static 10.10.30.10 255.255.0.0
   ```

## 4. Huatusco — `hua-mon01` (Zabbix 7.2 en contenedores)

### 4.1 La UI de Zabbix no carga (http://10.10.40.10:8080)

1. Desde el `ctl`, revisa los contenedores:
   ```bash
   ansible hua-mon01 -m shell -a "docker compose -f /opt/zabbix/docker-compose.yml ps" -b --vault-password-file ~/.nexo_vault_pass
   ```
2. Si alguno está caído o en reinicio, levántalos:
   ```bash
   ansible hua-mon01 -m shell -a "docker compose -f /opt/zabbix/docker-compose.yml up -d" -b --vault-password-file ~/.nexo_vault_pass
   ```
3. Revisa los logs del contenedor que falle:
   ```bash
   ansible hua-mon01 -m shell -a "docker compose -f /opt/zabbix/docker-compose.yml logs --tail 50 zabbix-server" -b --vault-password-file ~/.nexo_vault_pass
   ```
   (Cambia `zabbix-server` por `zabbix-web-nginx-pgsql`, `postgres` o `zabbix-agent2` según el caso.)
4. Si la BD no arranca, revisa espacio en disco y que el volumen de Postgres no esté corrupto:
   ```bash
   ansible hua-mon01 -m shell -a "df -h /opt/zabbix && docker volume ls | grep zabbix" -b --vault-password-file ~/.nexo_vault_pass
   ```
5. Si el stack no se recupera, re-corre el rol (recrea los contenedores sin borrar la BD):
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook test-huatusco-mon.yml --vault-password-file ~/.nexo_vault_pass
   ```
   (Usa el playbook con el que se probó el rol; si no existe, `site.yml`.)
6. Acceso desde el host: la UI no se alcanza directo porque el host no ve `nexo-net`. Reenvía el puerto:
   ```bash
   VBoxManage controlvm nexo-hua-mon01 natpf1 "zabbix-web,tcp,,8080,,8080"
   ```
   Luego abre http://127.0.0.1:8080. (La regla se pierde al apagar la VM; para hacerla permanente agrega `hua.vm.network "forwarded_port", guest: 8080, host: 8080` al `Vagrantfile`.)

### 4.2 Los hosts no se auto-registran

1. En la UI: Alerts → Actions → Autoregistration actions. Deben existir y estar **Enabled**: una para Linux (condición "Host name does not contain -win") y una para Windows ("contains -win").
2. Si faltan, re-corre el rol (las crea por API):
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook test-huatusco-mon.yml --vault-password-file ~/.nexo_vault_pass
   ```
3. Revisa que el agente del host apunte al servidor correcto:
   - Linux: `Server=10.10.40.10` y `ServerActive=10.10.40.10` en `/etc/zabbix/zabbix_agent2.conf`.
   - Windows: lo mismo en `C:\Program Files\Zabbix Agent 2\zabbix_agent2.conf`.
4. Nota: en Zabbix 7.2 el token de la API va en la cabecera `Authorization: Bearer`, no en el cuerpo de la petición. Si el rol falla al crear las acciones, revisa que el rol use la cabecera (ver PR #5).

### 4.3 El montaje NFS (`/srv/nas/compartido`) se perdió

```bash
ansible hua-mon01 -m shell -a "mount | grep nas; ls /srv/nas/compartido" -b --vault-password-file ~/.nexo_vault_pass
```

Si no está montado, re-corre el rol (el montaje es una tarea de Ansible) o móntalo a mano:

```bash
ansible hua-mon01 -m shell -a "mount -t nfs 10.10.20.10:/srv/nas/compartido /srv/nas/compartido" -b --vault-password-file ~/.nexo_vault_pass
```

Verifica que `coa-sto01` esté encendido y exportando el NFS.

### 4.4 Acceso a Keycloak desde la laptop del presentador

Todo lo de esta sección es del **entorno de laboratorio de la laptop**; no es código Ansible ni parte del despliegue: sirve para que el navegador de la laptop llegue a Keycloak (`auth.sierraverde.test`) durante la presentación y las pruebas de SSO (el login OIDC del portal y el login SAML de Zabbix redirigen el navegador a Keycloak).

1. En `/etc/hosts` de la laptop:
   ```
   127.0.0.1 auth.sierraverde.test
   ```
2. Regla NAT de VirtualBox en `nexo-xal-id01` (host 8443 → guest 443):
   ```bash
   VBoxManage controlvm nexo-xal-id01 natpf1 "keycloak,tcp,,8443,,443"
   ```
   Comprueba que existe:
   ```bash
   VBoxManage showvminfo nexo-xal-id01 --machinereadable | grep -i keycloak
   ```
3. VirtualBox **no puede ligar el puerto 443 del host** (es privilegiado, menor que 1024) aunque la regla exista en la configuración de la VM; por eso se usa el 8443 y se redirige el 443 local hacia él con iptables en la laptop:
   ```bash
   sudo iptables -t nat -A OUTPUT -p tcp -d 127.0.0.1 --dport 443 -j REDIRECT --to-port 8443
   ```
   Así el navegador puede usar `https://auth.sierraverde.test` (puerto 443) y la conexión termina en Keycloak por el 8443.
4. Si existe una regla `keycloak443` (host 443 → guest 443), **bórrala**: no liga el puerto en el host y solo confunde:
   ```bash
   VBoxManage controlvm nexo-xal-id01 natpf1 delete keycloak443
   ```
5. Si Keycloak no responde, revisa que Nginx escuche en 443 dentro de `xal-id01` (a veces el servicio no recarga solo tras habilitar el sitio); si solo escucha en 80, recárgalo:
   ```bash
   ansible xalapa -m shell -a "ss -ltn | grep -E ':(80|443)'" -b --vault-password-file ~/.nexo_vault_pass
   ```
   Si no aparece el 443:
   ```bash
   ansible xalapa -m shell -a "systemctl reload nginx && ss -ltn | grep ':443'" -b --vault-password-file ~/.nexo_vault_pass
   ```
6. Verifica el acceso desde la laptop:
   ```bash
   curl -sk https://auth.sierraverde.test:8443/realms/sierraverde/.well-known/openid-configuration | head -c 300
   curl -sk https://auth.sierraverde.test/realms/sierraverde/.well-known/openid-configuration | head -c 300
   ```
   Ambas deben devolver el JSON de descubrimiento (la segunda pasa por el REDIRECT 443 → 8443).

La regla iptables del paso 3 es de la laptop y se pierde al reiniciarla; si la presentación es tras un reinicio, vuelve a aplicarla. La entrada de `/etc/hosts` y la regla NAT de VirtualBox sí persisten.

## 5. Nube — `cld-app01` (portal de trazabilidad)

### 5.1 El portal no responde por HTTPS

1. Desde el `ctl`, revisa los contenedores:
   ```bash
   ansible cld-app01 -m shell -a "docker compose -f /opt/portal/docker-compose.yml ps" -b --vault-password-file ~/.nexo_vault_pass
   ```
2. Si alguno está caído, levántalos:
   ```bash
   ansible cld-app01 -m shell -a "docker compose -f /opt/portal/docker-compose.yml up -d" -b --vault-password-file ~/.nexo_vault_pass
   ```
3. Revisa los logs:
   ```bash
   ansible cld-app01 -m shell -a "docker compose -f /opt/portal/docker-compose.yml logs --tail 50 portal" -b --vault-password-file ~/.nexo_vault_pass
   ```
   (Cambia `portal` por `db` o `nginx` según el caso.)
4. Si el portal no se recupera, re-corre el rol (idempotente):
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook test-cloud-portal.yml --vault-password-file ~/.nexo_vault_pass
   ```
   Nota: si el túnel WireGuard ya existe, pasa la llave del laboratorio para no perder el peer:
   ```bash
   ansible-playbook test-cloud-portal.yml --vault-password-file ~/.nexo_vault_pass -e cloud_wg_lab_public_key="<llave_pública_de_hua-mon01>"
   ```
   (La llave pública de `hua-mon01` está en `/etc/wireguard/publickey` de ese host.)

### 5.2 La VM no responde por SSH ni por HTTPS

1. Revisa el estado en Azure:
   ```bash
   az vm show -g rg-nexo -n cld-app01 --query "{estado:powerState, ip:publicIps}" -o tsv
   az vm list -g rg-nexo -d -o table
   ```
2. Si está apagada o deallocated, enciéndela:
   ```bash
   az vm start -g rg-nexo -n cld-app01
   ```
3. Si SSH falla pero la VM está encendida, revisa el NSG (debe permitir `22/TCP`) y que la IP pública no haya cambiado:
   ```bash
   cd ~/nexo-como-codigo/infra/cloud && tofu output
   ```
   Si la IP cambió, actualiza `ansible_host` de `cld-app01` en `ansible/inventory/hosts.ini`.
4. Si la VM está dañada, destrúyela y recréala con OpenTofu (la IP pública es estática, así que se conserva):
   ```bash
   cd ~/nexo-como-codigo/infra/cloud
   tofu destroy -target=azurerm_linux_virtual_machine.cld
   tofu apply
   ```
   Luego re-corre el rol `cloud_portal` para reinstalar el portal.

### 5.3 El túnel WireGuard está caído

1. Revisa el estado en ambos extremos:
   ```bash
   ansible hua-mon01 -m shell -a "wg show" -b --vault-password-file ~/.nexo_vault_pass
   ansible cld-app01 -m shell -a "wg show" -b --vault-password-file ~/.nexo_vault_pass
   ```
   Debe haber `latest handshake` reciente en `hua-mon01`. Si no hay handshake, el túnel no está estableciendo conexión.
2. Reinicia WireGuard en el laboratorio (es el que inicia la conexión, porque está detrás de NAT):
   ```bash
   ansible hua-mon01 -m shell -a "wg-quick down wg0; wg-quick up wg0; wg show" -b --vault-password-file ~/.nexo_vault_pass
   ```
3. Si sigue sin handshake, revisa que el puerto `51820/UDP` esté abierto en el NSG de Azure y que la IP pública de `cld-app01` no haya cambiado (el `Endpoint` en `hua-mon01` es `20.25.253.143:51820`).
4. Verifica el ping y la base de datos por el túnel:
   ```bash
   ansible hua-mon01 -m shell -a "ping -c 3 10.10.99.2 && bash -c '(echo > /dev/tcp/10.10.99.2/5432) && echo Postgres-5432-alcanzable'" -b --vault-password-file ~/.nexo_vault_pass
   ```
5. Si las llaves se perdieron, genera un par nuevo en el host afectado y actualiza el peer en el otro extremo (ver sección 5.1, paso 4 para la nube; en `hua-mon01` edita `/etc/wireguard/wg0.conf`).

### 5.4 Destrucción de la nube (fin del proyecto)

Al terminar el proyecto, destruye toda la infraestructura para no gastar el crédito:

```bash
cd ~/nexo-como-codigo/infra/cloud
tofu destroy
```

Guarda la salida como evidencia (costo y destrucción) para el informe. El crédito de Azure for Students (100 USD, expira 06/12/2027) no se renueva; si la VM sigue encendida, el costo es de ~36–40 USD/mes.

## 6. Recuperación total (todo caído)

Si varios componentes fallan a la vez, re-corre todo desde el `ctl` en este orden:

```bash
cd ~/nexo-como-codigo/ansible
ansible-playbook site.yml --vault-password-file ~/.nexo_vault_pass
```

Los roles son idempotentes: una segunda corrida debe terminar con `changed=0` (o casi). Si `site.yml` no cubre algún rol, corre su playbook de prueba (`test-cloud-portal.yml`, `test-huatusco-mon.yml`, `test-zabbix-agent.yml`).

Si una VM local no arranca, levántala con Vagrant desde el host:

```bash
cd ~/nexo-como-codigo/infra/local
vagrant up hua-mon01 cor-win01
vagrant status
```

Si la nube no existe, recréala (ver 5.2, paso 4).

## 7. Respaldo y restauración

- **Zabbix (BD):** la base de datos vive en un volumen Docker en `hua-mon01` (`/opt/zabbix`). No hay respaldo automático configurado; antes de un cambio grande, respalda el volumen:
  ```bash
  ansible hua-mon01 -m shell -a "docker compose -f /opt/zabbix/docker-compose.yml stop zabbix-server && docker run --rm -v zabbix_postgres_data:/data -v /tmp:/backup alpine tar czf /backup/zabbix-db-$(date +%F).tar.gz -C /data . && docker compose -f /opt/zabbix/docker-compose.yml start zabbix-server" -b --vault-password-file ~/.nexo_vault_pass
  ```
  (Ajusta el nombre del volumen según `docker volume ls`.)
- **Portal (BD):** igual, volumen Docker en `cld-app01` (`/opt/portal`). El Integrante B respalda esta BD por el túnel WireGuard (Postgres `5432` en `10.10.99.2`).
- **NAS:** el respaldo diario de Coatepec es responsabilidad del Integrante B (cron 02:00 en `coa-sto01`).
- **Código:** todo vive en GitHub (`TilinTactico/nexo-como-codigo`); las ramas nunca se borran tras fusionar un PR.

## 8. Contactos y escalamiento

| Área | Responsable | Notas |
|---|---|---|
| Xalapa (LDAP, Keycloak, DNS, rol `common`) | Integrante A | DNS `sierraverde.test` y SMTP dependen de su parte |
| Coatepec (correo, RAID/NAS, respaldo) | Integrante B | La contraseña real de SMTP (`vault_smtp_zabbix_pass`) sigue en marcador; sin ella no hay alertas por correo |
| Córdoba, Huatusco y nube | Khristian Pommier Gómez (Integrante C) | Este runbook |
| Curso | Dr. Juan Carlos Jiménez Márquez | Administración Avanzada de Servicios |

**Pendientes que bloquean la integración completa:** SMTP (B debe poner la contraseña real en el Vault; después, asignar el medio SMTP al usuario Admin y crear la acción de alerta en la UI de Zabbix) y DNS `sierraverde.test` (Xalapa). El rol `common` reporta `changed` en la tarea de DNS en cada corrida; es un detalle conocido, no un fallo.

---
Firmado: Khristian Pommier Gómez, Integrante C.
