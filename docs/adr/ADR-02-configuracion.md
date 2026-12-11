# ADR-02: Gestión de Configuración, Identidad Centralizada y Seguridad de Secretos

- **Estado:** Aceptado e implementado
- **Fecha:** 2026-12-05 (actualizado 2026-12-09)
- **Responsable:** Jesús Onofre Rodríguez Cortés (Integrante A — Sede Xalapa)
- **Capa tecnológica:** Configuración

## 1. Contexto

La plataforma **NEXO como Código** para Grupo Sierra Verde Agroindustrial requiere configurar de forma reproducible, idempotente y sin intervención manual cinco nodos heterogéneos: cuatro VMs locales en `nexo-net` (`10.10.0.0/16`, combinando Debian 12, Debian 13 y Windows Server 2025) y un nodo Debian 13 en Azure (`cld-app01`). Además, la sede corporativa Xalapa (`xal-id01`) debe proveer DNS interno, directorio LDAP y proveedor de identidad SSO antes de integrar el resto de sedes.

## 2. Opciones consideradas

1. **Ansible (sin agentes) + Ansible Vault + Gitleaks:** Orquestación centralizada desde `ctl-nexo01` mediante roles declarativos sobre SSH (Linux) y WinRM (Windows).
2. **Puppet / SaltStack:** Herramientas basadas en arquitectura maestro-agente con catálogo compilado o bus de mensajes.
3. **Scripts imperativos (Bash + PowerShell DSC / cloud-init):** Automatización directa por sistema operativo sin un motor común de estado deseado.
4. **FreeIPA todo-en-uno (evaluado para identidad en Xalapa):** Solución integrada de directorio y Kerberos/DNS en lugar de OpenLDAP + Keycloak + BIND9.

## 3. Criterios de comparación

| Criterio | Ansible + Vault | Puppet / SaltStack | Scripts Bash / PowerShell |
| :--- | :--- | :--- | :--- |
| Soporte híbrido Linux + Windows | Nativo sin agentes (SSH + WinRM NTLM) | Requiere instalar y registrar agente en cada nodo | Dos stacks separados sin inventario unificado |
| Idempotencia | Nativa en módulos declarativos (`ansible.builtin`, `community.*`, `ansible.windows`) | Nativa, con mayor sobrecarga de servidor maestro | Manual; propensa a fallos en segunda ejecución |
| Gestión de secretos | Integrada con cifrado AES-256 (`ansible-vault`) + `gitleaks` | Requiere Hiera-eyaml o integración externa | Sin mecanismo nativo; alto riesgo de fuga en Git |
| Consumo de recursos en laboratorio | Mínimo (solo Python en control y nodos Linux; sin demonio residente) | Medio (servidor maestro + agentes activos) | Mínimo |
| Curva de colaboración (3 integrantes) | Alta legibilidad en YAML y roles separados por sede | Curva moderada (DSL propio y PKI de agentes) | Difícil de mantener y depurar entre sedes |

## 4. Decisión

Se selecciona **Ansible** ejecutado desde el nodo de control `ctl-nexo01` (`10.10.10.5`) con roles desacoplados por sede (`common`, `xalapa_iam`, `coatepec_mail`, `coatepec_storage`, `backup_trazabilidad`, `cordoba_win`, `huatusco_mon`, `zabbix_agent` y `cloud_portal`).

### Respuestas a las preguntas clave de la capa

- **¿Cómo configura Windows y Linux?** En el inventario (`ansible/inventory/hosts.ini`), los nodos Linux (`xal-id01`, `coa-sto01`, `hua-mon01` y `cld-app01`) se administran vía **SSH** usando `/usr/bin/python3` y módulos `ansible.builtin`/`community.*`. El nodo Windows Server 2025 (`cor-win01`, `10.10.30.10`) se administra vía **WinRM sobre NTLM (puerto 5985)** con la colección `ansible.windows` dentro del rol `cordoba_win`, sin instalar agentes adicionales.
- **¿Cómo garantiza idempotencia?** Mediante módulos declarativos, plantillas Jinja2 verificadas y *handlers* condicionados, además de protecciones explícitas contra deriva como los hooks de `dhclient` (`nodnsupdate`) y `dhcpcd` (`/etc/dhcpcd.enter-hook` + `nohook resolv.conf` en Debian 13) en el rol `common`, y la resolución de `hua-mon01` vía DNS interno de Docker (`zabbix-agent2`). La convergencia se valida corriendo `make configure` dos veces consecutivas sin efectos colaterales.
- **¿Cómo maneja secretos?** Todas las credenciales operativas se almacenan cifradas con AES-256 en `ansible/group_vars/all/vault.yml` usando una clave externa al repositorio (`~/.nexo_vault_pass`). Un hook de `pre-commit` con `gitleaks` (ejecutado en `make lint`) bloquea cualquier contraseña o token antes del commit.

### Decisiones específicas de identidad en Xalapa (`xal-id01`)

- **BIND9 y OpenLDAP** operan como paquetes nativos de Debian 12 por bajo consumo de RAM y estabilidad de red en `10.10.10.10`; se descartó FreeIPA por requerir más de 2 GB de RAM dedicados y menor flexibilidad para OIDC moderno.
- **Keycloak 26.0 y PostgreSQL 16** corren en contenedores Docker con volumen persistente (`keycloak_pgdata`) y límites JVM (`-Xms256m -Xmx512m`) detrás de Nginx HTTPS (`auth.sierraverde.test`), federando OpenLDAP (`openldap-sierraverde`) hacia el portal de trazabilidad (OIDC + PKCE) y Zabbix 7.2 (SAML 2.0, cliente `zabbix-web`) mediante módulos declarativos `community.general.keycloak_*`.

## 5. Consecuencias aceptadas

- **Positivas:** Configuración 100 % reproducible en Linux y Windows desde un único punto de entrada (`Makefile`), cero contraseñas en texto plano en Git, pruebas automatizadas (`make test` y `make lint`) y separación limpia por roles para trabajo en paralelo.
- **Negativas / compensaciones:** El laboratorio utiliza un certificado TLS autofirmado (requiere `-k` o instalar la CA interna en clientes) y `dnssec-validation no` + `forward only` en BIND9 para evitar fallos de validación DNSSEC detrás de VirtualBox NAT; además, WinRM en laboratorio corre sobre HTTP/5985 en red aislada `nexo-net` en lugar de HTTPS con PKI corporativa.

## 6. Fuentes consultadas

- Documentación oficial de Ansible (Linux, Windows/WinRM y Vault): https://docs.ansible.com/ansible/latest/
- Colección `community.general` (módulos `keycloak_*`): https://docs.ansible.com/ansible/latest/collections/community/general/
- Colección `ansible.windows`: https://docs.ansible.com/ansible/latest/collections/ansible/windows/
- Documentación de Gitleaks y `pre-commit`: https://github.com/gitleaks/gitleaks

---

**Firma del responsable:** Jesús Onofre Rodríguez Cortés — Integrante A
