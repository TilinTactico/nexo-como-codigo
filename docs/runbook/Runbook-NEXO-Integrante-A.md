# Runbook — Recuperación de Xalapa (IAM/DNS) y Orquestación (NEXO como Código)

- **Responsable:** Integrante A — Sede Xalapa (Corporativo) y Orquestación
- **Nodos cubiertos:** `ctl-nexo01` (control Ansible) y `xal-id01` (`10.10.10.10`)
- **Servicios críticos:** BIND9 (DNS), OpenLDAP (directorio), Keycloak 26 + PostgreSQL 16 (Docker), Nginx HTTPS (`auth.sierraverde.test`) y `Makefile` maestro.
- **RTO estimado de `xal-id01`:** 8–12 minutos desde cero (`vagrant up xal-id01` + `site.yml --limit xalapa`).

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

### 2.1 BIND9 no resuelve nombres internos o externos

1. Verificar el estado del servicio y la sintaxis de zonas dentro de `xal-id01`:
   ```bash
   ansible xalapa -b -m shell -a "systemctl status named --no-pager && named-checkconf" --vault-password-file ~/.nexo_vault_pass
   ```
2. Comprobar que `/etc/resolv.conf` apunte a `10.10.10.10` (el rol `common` instala el hook `nodnsupdate` para `dhclient` y `/etc/dhcpcd.enter-hook` + `nohook resolv.conf` para `dhcpcd` en Debian 13).
3. Si persiste el fallo, reaplicar la configuración declarativa:
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit xalapa --vault-password-file ~/.nexo_vault_pass
   ```
4. **Verificación:** `dig @10.10.10.10 auth.sierraverde.test +short` devuelve `10.10.10.10` y `dig @10.10.10.10 debian.org +short` resuelve una IP externa.

### 2.2 OpenLDAP (`slapd`) no responde o falla la autenticación

1. Comprobar estado del demonio y puerto `389`:
   ```bash
   ansible xalapa -b -m shell -a "systemctl is-active slapd && ss -tlnp | grep 389" --vault-password-file ~/.nexo_vault_pass
   ```
2. Validar consulta anónima a la estructura base:
   ```bash
   ldapsearch -x -H ldap://10.10.10.10 -b "dc=sierraverde,dc=test" "(ou=xalapa)" dn
   ```
3. Si `slapd` está detenido o corrupto, reiniciarlo o reaplicar el rol `xalapa_iam` con `ansible-playbook site.yml --limit xalapa --vault-password-file ~/.nexo_vault_pass`.
4. **Verificación:** `bash tests/smoke_tests.sh` aprueba las dos pruebas de OpenLDAP (estructura base y *bind* de `prueba.xalapa`).

### 2.3 Keycloak 26 o Nginx HTTPS (`auth.sierraverde.test`) no cargan

1. Inspeccionar contenedores de Keycloak/PostgreSQL y el servicio Nginx en `xal-id01`:
   ```bash
   ansible xalapa -b -m shell -a "docker ps -a && systemctl is-active nginx" --vault-password-file ~/.nexo_vault_pass
   ```
2. Revisar registros en caso de reinicios continuos (memoria JVM limitada a `-Xms256m -Xmx512m`):
   ```bash
   ansible xalapa -b -m shell -a "docker logs --tail 50 keycloak" --vault-password-file ~/.nexo_vault_pass
   ```
3. Confirmar la redirección HTTP→HTTPS y el *endpoint* OIDC:
   ```bash
   curl -skI http://auth.sierraverde.test | head -n 5
   curl -sk https://auth.sierraverde.test/realms/sierraverde/.well-known/openid-configuration | head -c 200
   ```
4. Si faltan el realm `sierraverde`, el proveedor `openldap-sierraverde` o los clientes `portal-trazabilidad` / `zabbix-web`, reaplicar el rol:
   ```bash
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit xalapa --vault-password-file ~/.nexo_vault_pass
   ```
5. **Verificación:** `curl` devuelve HTTP `200` y `smoke_tests.sh` emite un JWT válido para `prueba.xalapa`.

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

Si la VM `xal-id01` sufre corrupción de disco o se destruye durante el simulacro:

1. En el equipo anfitrión, destruir y recrear únicamente `xal-id01`:
   ```bash
   cd infra/local
   vagrant destroy -f xal-id01
   vagrant up xal-id01
   ```
2. En `ctl-nexo01`, limpiar la llave SSH anterior si cambió el *host key* y aprovisionar la sede:
   ```bash
   ssh-keygen -R 10.10.10.10
   cd ~/nexo-como-codigo/ansible
   ansible-playbook site.yml --limit xalapa --vault-password-file ~/.nexo_vault_pass
   ```
3. Actualizar la confianza SAML en Huatusco si se regeneró el certificado del IdP:
   ```bash
   ansible-playbook site.yml --limit huatusco --vault-password-file ~/.nexo_vault_pass
   ```
4. **Verificación:** `cd ~/nexo-como-codigo && bash tests/smoke_tests.sh` reporta `10 aprobadas | 0 fallidas` y una segunda corrida sobre `xalapa` cierra con `changed=0`.

## 4. Fallos comunes en el nodo de control (`ctl-nexo01`)

- **`ldapsearch: command not found` en `make test`:** Instalar `sudo apt-get install -y ldap-utils` en `ctl-nexo01`.
- **`Attempting to decrypt but no vault secrets found`:** Falta la bandera `--vault-password-file ~/.nexo_vault_pass` o el archivo no existe en el usuario actual.
- **`Permission denied` o `UNREACHABLE`:** Verificar que la VM destino esté encendida (`vagrant status` en el anfitrión) y que la interfaz `nexo-net` tenga IP asignada en `10.10.0.0/16`.
- **Bloqueo de `pre-commit` / `gitleaks`:** Nunca hacer `--no-verify`; cifrar el secreto dentro de `ansible/group_vars/all/vault.yml` con `ansible-vault edit` y volver a correr `make lint`.

## 5. Escalación

- **DNS, OpenLDAP, Keycloak, Vault y `Makefile`:** Integrante A (Xalapa).
- **Correo (Postfix/Dovecot/Roundcube), NAS y respaldos PostgreSQL:** Integrante B (Coatepec).
- **Windows Server, Zabbix, WireGuard y Azure (`cld-app01` / `stnexobackups`):** Integrante C (Huatusco / Córdoba / Nube).
