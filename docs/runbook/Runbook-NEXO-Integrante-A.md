# Runbook — Recuperación de Xalapa (IAM/DNS) y Orquestación (NEXO como Código)

- **Responsable:** Jesús Onofre Rodríguez Cortés — Integrante A (Sede Xalapa y Orquestación)
- **Nodos cubiertos:** `ctl-nexo01` (`10.10.10.5`, control Ansible) y `xal-id01` (`10.10.10.10`)
- **Servicios críticos:** BIND9 (DNS), OpenLDAP (`slapd`), Keycloak 26.0 + PostgreSQL 16 (Docker), Nginx HTTPS (`auth.sierraverde.test`) y `Makefile` maestro.

## Matriz de Detección y RTO (Objetivos de Recuperación)

| Escenario de falla | Detección en monitoreo / pruebas | Mecanismo de recuperación (solo código) | RTO objetivo / medido |
| :--- | :--- | :--- | :--- |
| Deriva o caída de BIND9 (DNS) | Zabbix (`xal-id01`: resolución DNS / servicio `named`) + `smoke_tests.sh` | `ansible-playbook site.yml --limit xalapa` | 2–3 min (idempotente) |
| Caída de OpenLDAP (`slapd`) | Zabbix (`xal-id01`: puerto `389` / servicio `slapd`) + `smoke_tests.sh` | `ansible-playbook site.yml --limit xalapa` | 2–3 min |
| Eliminación o caída del contenedor Keycloak | Zabbix (`xal-id01` / fallo OIDC-SAML) + `curl` a `.well-known/openid-configuration` | `ansible-playbook site.yml --limit xalapa` (datos persistidos en volumen PostgreSQL) | 2–4 min |
| Destrucción total de la VM `xal-id01` | Alerta Zabbix (*host unavailable* en `xal-id01`) + notificación SMTP a Coatepec | `vagrant destroy/up xal-id01` + `site.yml --limit xalapa` + `--limit huatusco` | 8–12 min |

> **Regla de simulacro:** Todos los escenarios se recuperan sin ediciones manuales en el servidor. El reenvío NAT `443 -> 8443` de `xal-id01` está codificado en `infra/local/Vagrantfile`; solo verificar que la regla `REDIRECT` de `iptables` en Linux (o `netsh interface portproxy` en Windows) del equipo anfitrión (documentada en `README.md`) siga activa si el host se reinició.

## 1. Verificación rápida (salud del sistema)

Ejecutar desde `ctl-nexo01`:

```bash
cd ~/nexo-como-codigo

# 1. Conectividad Ansible y Vault
cd ansible && ansible xalapa -m ping --vault-password-file ~/.nexo_vault_pass

# 2. Pruebas de humo E2E (DNS, OpenLDAP, Nginx HTTPS y token JWT en Keycloak)
cd ~/nexo-como-codigo && bash tests/smoke_tests.sh

# 3. Validación de sintaxis y detección de secretos
make lint
```

Resultado esperado: `pong` en `xal-id01`, `10 aprobadas | 0 fallidas` en `smoke_tests.sh` y `Passed` en `pre-commit`.

## 2. Xalapa — `xal-id01` (DNS, OpenLDAP y Keycloak SSO)

### 2.1 Deriva o caída en BIND9 (DNS interno/externo)

- **Detección:** Falla de resolución en `sierraverde.test`, alerta de servicio `named` en Zabbix o fallo en los checks de DNS de `tests/smoke_tests.sh`.

1. Verificar el estado del servicio y la sintaxis de zonas dentro de `xal-id01`:
   ```bash
   ansible xalapa -b -m shell -a "systemctl status named --no-pager && named-checkconf" --vault-password-file ~/.nexo_vault_pass
   ```
2. Comprobar que `/etc/resolv.conf` apunte a `10.10.10.10` (el rol `common` instala el hook `nodnsupdate` para `dhclient` y `/etc/dhcpcd.enter-hook` + `nohook resolv.conf` para `dhcpcd` en Debian 13).
3. Corregir la deriva reaplicando el estado declarativo sin tocar archivos a mano:
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit xalapa --vault-password-file ~/.nexo_vault_pass
   ```
4. **Verificación:** `dig @10.10.10.10 auth.sierraverde.test +short` devuelve `10.10.10.10`, `dig @10.10.10.10 debian.org +short` resuelve una IP externa y una segunda ejecución del playbook cierra sin cambios colaterales.

### 2.2 OpenLDAP (`slapd`) no responde o falla la autenticación

- **Detección:** Alerta de disponibilidad del puerto `389` en Zabbix o error de *bind* en Keycloak y `tests/smoke_tests.sh`.

1. Comprobar estado del demonio y puerto `389`:
   ```bash
   ansible xalapa -b -m shell -a "systemctl is-active slapd && ss -tlnp | grep 389" --vault-password-file ~/.nexo_vault_pass
   ```
2. Validar consulta anónima a la estructura base:
   ```bash
   ldapsearch -x -H ldap://10.10.10.10 -b "dc=sierraverde,dc=test" "(ou=xalapa)" dn
   ```
3. Si `slapd` está detenido o corrupto, reaplicar el rol `xalapa_iam` mediante código:
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit xalapa --vault-password-file ~/.nexo_vault_pass
   ```
4. **Verificación:** `bash tests/smoke_tests.sh` aprueba las pruebas de OpenLDAP (estructura base y *bind* de `prueba.xalapa`).

### 2.3 Caída o eliminación del contenedor Keycloak 26 / Nginx HTTPS

- **Detección:** El portal en la nube (`cld-app01`) y el login SAML de Zabbix dejan de autenticar, `https://auth.sierraverde.test` devuelve `502`/`503` y `docker ps` muestra el contenedor `keycloak` ausente o en reinicio.
- **Persistencia:** La configuración de realms, clientes (`portal-trazabilidad`, `zabbix-web`) y federación LDAP vive en el volumen persistente de `postgres:16-alpine`; eliminar el contenedor `keycloak` no borra el estado del directorio ni obliga a reconfigurar los servicios integrados.

1. Inspeccionar contenedores de Keycloak/PostgreSQL y el servicio Nginx en `xal-id01`:
   ```bash
   ansible xalapa -b -m shell -a "docker ps -a && systemctl is-active nginx" --vault-password-file ~/.nexo_vault_pass
   ```
2. Revisar registros en caso de reinicios continuos (memoria JVM limitada a `-Xms256m -Xmx512m`):
   ```bash
   ansible xalapa -b -m shell -a "docker logs --tail 50 keycloak" --vault-password-file ~/.nexo_vault_pass
   ```
3. Reconstruir el contenedor y validar realms/clientes exclusivamente por código:
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit xalapa --vault-password-file ~/.nexo_vault_pass
   ```
4. **Verificación:**
   ```bash
   curl -sk https://auth.sierraverde.test/realms/sierraverde/.well-known/openid-configuration | head -c 200
   cd ~/nexo-como-codigo && bash tests/smoke_tests.sh
   ```
   `curl` responde HTTP `200`, `smoke_tests.sh` emite un JWT válido para `prueba.xalapa` y tanto el portal en Azure (OIDC) como Zabbix (SAML) vuelven a autenticar sin reconfigurar clientes.

### 2.4 Error de SAML en Zabbix (`Role` duplicado o NameID inválido)

El cliente `zabbix-web` requiere `saml_name_id_format: "unspecified"` y la eliminación del *client scope* `role_list` (automatizado mediante `community.general.keycloak_clientscope_type` en `xalapa_iam/tasks/keycloak_federation.yml`).

1. Si el cliente fue modificado manualmente en la consola web, reaplicar el playbook en Xalapa:
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit xalapa --vault-password-file ~/.nexo_vault_pass
   ```
2. Si `xal-id01` se reconstruyó por completo y regeneró su certificado SAML, re-ejecutar también la sede Huatusco (`ansible-playbook site.yml --limit huatusco --vault-password-file ~/.nexo_vault_pass`) para que `huatusco_mon` descargue el nuevo `/opt/zabbix/certs/idp.crt`.
3. **Verificación:** La segunda corrida sobre `xalapa` cierra con `changed=0` y el inicio de sesión SAML en Zabbix (`http://10.10.40.10:8080`) autentica a `prueba.xalapa`.

## 3. Recuperación total de `xal-id01` (reconstrucción desde cero)

- **Detección:** Zabbix marca `xal-id01` como no disponible y dispara alerta por correo hacia `coa-sto01`.

1. En el equipo anfitrión, destruir y recrear únicamente `xal-id01` (la regla NAT `443 -> 8443` se aplica automáticamente desde `infra/local/Vagrantfile`):
   ```bash
   cd infra/local
   vagrant destroy -f xal-id01
   vagrant up xal-id01
   ```
2. En `ctl-nexo01`, reconstruir la sede y resincronizar SAML/servicios en un solo comando con `make sync-config` (purga automáticamente `known_hosts` y la caché ARP de `10.10.10.10` e inyecta en memoria las salidas de OpenTofu sin modificar `vars.yml` ni `vault.yml`; validado en `23m 24s` con `failed=0` y `unreachable=0`):
   ```bash
   cd ~/nexo-como-codigo
   make sync-config
   ```
3. *(Alternativa focalizada)* Si solo necesitas reaplicar Xalapa y actualizar la confianza SAML en Huatusco sin correr el resto del inventario:
   ```bash
   cd ~/nexo-como-codigo
   make sync-config LIMIT=xalapa,huatusco
   ```
4. **Verificación:** `cd ~/nexo-como-codigo && bash tests/smoke_tests.sh` reporta `10 aprobadas | 0 fallidas`, una segunda corrida sobre `xalapa` cierra con `changed=0` y `xal-id01` vuelve a estado verde automáticamente en el tablero de Zabbix.

## 4. Fallos comunes en el nodo de control (`ctl-nexo01`)

- **`ldapsearch: command not found` en `make test`:** Instalar `sudo apt-get install -y ldap-utils` en `ctl-nexo01`.
- **`Attempting to decrypt but no vault secrets found`:** Falta la bandera `--vault-password-file ~/.nexo_vault_pass` o el archivo no existe en el usuario actual.
- **`Permission denied` o `UNREACHABLE`:** Verificar que la VM destino esté encendida (`vagrant status` en el anfitrión) y que la interfaz `nexo-net` tenga IP asignada en `10.10.0.0/16`.
- **`Connection timed out` tras destruir y recrear una VM local (ARP obsoleto en VirtualBox):** `make sync-config` purga automáticamente la tabla ARP de las 4 IPs privadas (`10.10.10.10`, `10.10.20.10`, `10.10.30.10`, `10.10.40.10`) usando la regla de mínimo privilegio `/etc/sudoers.d/nexo-arp-flush` (`NOPASSWD: ip neigh del 10.10.*`). Si recreas `ctl-nexo01`, vuelve a generar esa regla según el `README.md`.
- **Bloqueo de `pre-commit` / `gitleaks`:** Nunca hacer `--no-verify`; cifrar el secreto dentro de `ansible/group_vars/all/vault.yml` con `ansible-vault edit` y volver a correr `make lint`.

## 5. Escalación

- **DNS, OpenLDAP, Keycloak, Vault y `Makefile`:** Integrante A (Xalapa).
- **Correo (Postfix/Dovecot/OpenDKIM), RAID/NAS y respaldos PostgreSQL:** Integrante B (Coatepec).
- **Windows Server, Zabbix, WireGuard y Azure (`cld-app01` / `stnexobackups`):** Integrante C (Huatusco / Córdoba / Nube).
