# Declaración de Uso de Fuentes, Reutilización y Herramientas de IA

**Proyecto:** NEXO como Código — Grupo Sierra Verde Agroindustrial S.A. de C.V.  
**Experiencia Educativa:** Administración Avanzada de Servicios (FEI - UV)  
**Fecha:** 9 de diciembre de 2026  
**Integrantes:**
- **Integrante A (Xalapa):** Jesús Onofre Rodríguez Cortés
- **Integrante B (Coatepec):** Yazmín Rodríguez Salazar
- **Integrante C (Córdoba / Huatusco / Nube):** Khristian Pommier Gómez

---

## 1. Fuentes técnicas consultadas

El diseño y la codificación de la infraestructura se respaldaron en la documentación oficial de las tecnologías seleccionadas:

- **Aprovisionamiento:** Documentación oficial de Vagrant (VirtualBox Provider y `forwarded_port`) y OpenTofu / proveedor `hashicorp/azurerm`.
- **Gestión de configuración:** Documentación oficial de Ansible (`ansible.builtin`, `community.docker`, `ansible.windows`, `ansible-vault` y buenas prácticas de idempotencia).
- **Identidad y directorio:** Guías oficiales de OpenLDAP (`slapd`), Keycloak (federación LDAP, clientes OIDC con PKCE y SAML 2.0) y BIND9.
- **Correo y almacenamiento:** Documentación de Postfix, Dovecot, OpenDKIM, `mdadm` (RAID por software), NFS/Samba, PostgreSQL 17 (`pg_dump`/`psql`) y Azure CLI / Blob Storage.
- **Monitoreo y red híbrida:** Documentación de Zabbix 7.2 (API JSON-RPC `user.update`, registro automático, SAML y `zabbix-agent2`) y WireGuard (`wg-quick`).
- **Seguridad del repositorio:** Documentación de `pre-commit` y `gitleaks`.

## 2. Componentes reutilizados de unidades previas (U1–U7)

El equipo retomó los diseños funcionales construidos manualmente en las prácticas de las Unidades 1 a 7 y los tradujo a roles declarativos e idempotentes en Ansible y plantillas de OpenTofu:

- **U1 (Monitoreo):** Estructura de monitoreo con Zabbix y notificaciones SMTP, migrada al rol `huatusco_mon` y a contenedores Docker.
- **U3 (Correo):** Esquema del dominio `sierraverde.test` con SPF, DKIM y DMARC, automatizado en el rol `coatepec_mail`.
- **U4 (Almacenamiento):** Diseño del arreglo RAID por software, recursos compartidos NAS y política de respaldos, codificados en `coatepec_storage` y `backup_trazabilidad`.
- **U5 (Directorios e identidad):** Árbol LDAP con unidades organizacionales por sede y federación con Keycloak, automatizados en `xalapa_iam`.
- **U6 y U7 (Virtualización, contenedores y nube):** Topología base `10.10.0.0/16` con nodo Windows Server 2025 (`cordoba_win`), portal Flask de trazabilidad y enlace seguro sitio-a-nube mediante WireGuard (`10.10.99.0/24`).

## 3. Uso de herramientas de Inteligencia Artificial

Durante el desarrollo se utilizaron asistentes de IA generativa (como **Gemini**) como apoyo de ingeniería y diagnóstico bajo supervisión directa del equipo. En concreto, la IA asistió en:

1. **Borradores de automatización:** Estructuración inicial de tareas repetitivas en roles de Ansible, plantillas Jinja2 (`.j2`), el `Makefile` unificado y scripts de verificación (`smoke_tests`).
2. **Diagnóstico de incidencias de integración:** Análisis de trazas de error durante el simulacro desde cero, incluyendo el blindaje de `dhcpcd` en Debian 13 (`common`), el parámetro obligatorio `current_passwd` en la API `user.update` de Zabbix 7.2, el filtrado de `transaction_timeout` en `pg_dump 17`, el ajuste de `no_root_squash` en NFS y el cambio de interfaz de `hua-mon01` a DNS interno de Docker (`zabbix-agent2`).
3. **Estructuración documental:** Redacción de borradores de checklists de pruebas, ADRs, runbooks y consolidación del `README.md`.

Ningún secreto, contraseña, token o archivo de estado fue delegado a terceros sin cifrado; todas las credenciales operativas se gestionaron localmente mediante `ansible-vault` y archivos ignorados por Git.

## 4. Verificación del código asistido por IA

Todo fragmento sugerido o depurado con asistencia de IA fue revisado línea por línea por el integrante responsable de la sede y sometido a validación empírica antes de su fusión en `main` mediante Pull Requests:

- **Validación estática y de secretos:** Ejecución obligatoria de `make lint` (`ansible-playbook --syntax-check` y `gitleaks` vía `pre-commit`) y `vagrant validate`.
- **Pruebas desde cero (entorno vacío):** Reconstrucción completa con `make provision-local`, `make provision-cloud` y `make configure` logrando `failed=0` en los 5 nodos.
- **Prueba de idempotencia:** Segunda ejecución consecutiva de `make configure` verificando convergencia sin efectos colaterales.
- **Pruebas automatizadas y extremo a extremo (E2E):** Ejecución de `make test` (Xalapa 10/10, Coatepec 16/16), validación en vivo de túnel WireGuard, login OIDC en el portal Flask, login SAML en Zabbix, disparo de alertas SMTP hacia Coatepec y respaldo/restauración de PostgreSQL desde NAS y Azure Blob.
