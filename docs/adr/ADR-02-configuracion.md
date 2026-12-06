# ADR-02: Gestión de Configuración, Identidad Centralizada y Seguridad de Secretos

- **Estado:** Aceptado e implementado
- **Fecha:** 2026-12-05
- **Autor:** Integrante A — Sede Xalapa (Corporativo)

## Contexto

La plataforma **NEXO como Código** para Grupo Sierra Verde Agroindustrial requiere desplegar de forma reproducible y sin configuración manual los servicios base de cuatro sedes (Xalapa, Coatepec, Córdoba y Huatusco) más un nodo en nube sobre la red interna `nexo-net` (`10.10.0.0/16`). El nodo corporativo `xal-id01` debe proveer resolución DNS interna, directorio de identidades y autenticación única (SSO) antes de que las demás sedes se integren.

## Decisiones

1. **Orquestación con Ansible (sin agentes):** Se selecciona Ansible ejecutado desde el nodo de control `ctl-nexo01` con roles desacoplados (`xalapa_iam` y `common`) y verificación estricta de idempotencia (`changed=0` en segunda ejecución).
2. **Gestión de secretos con Ansible Vault + Gitleaks:** Todas las credenciales se cifran con AES-256 en `ansible/group_vars/all/vault.yml` usando una clave maestra fuera del repositorio (`~/.nexo_vault_pass`). Se habilita `pre-commit` con `gitleaks` para bloquear cualquier fuga accidental antes del commit.
3. **Servicios nativos vs. contenedores en `xal-id01`:**
   - **BIND9 y OpenLDAP** se instalan como paquetes nativos de Debian 12 por su bajo consumo de RAM, integración directa con `systemd` y estabilidad de red en `10.10.10.10`.
   - **Keycloak 26 y PostgreSQL 16** se despliegan en contenedores Docker con volumen persistente (`keycloak_pgdata`) y límites explícitos de memoria JVM (`-Xms256m -Xmx512m`) detrás de **Nginx con TLS** (`https://auth.sierraverde.test`), aislando dependencias de Java y garantizando portabilidad.
4. **Federación declarativa LDAP → OIDC:** El realm `sierraverde`, el proveedor OpenLDAP (`openldap-sierraverde`) con sus cuatro mapeadores explícitos (`username`, `email`, `firstName`, `lastName`) y el cliente `portal-trazabilidad` se definen completamente como código mediante `community.general.keycloak_*`.
5. **Estandarización Linux (`common`):** Todos los nodos Linux reciben `chrony` (NTP), zona horaria `America/Mexico_City`, paquetes base y DNS apuntando a `10.10.10.10` con un hook de `dhclient` (`nodnsupdate`) que evita sobrescrituras de VirtualBox NAT sin romper la idempotencia con `chattr +i`.

## Alternativas evaluadas

- **FreeIPA todo-en-uno:** Descartado por alto consumo de RAM (>2 GB dedicados) y menor flexibilidad para exponer OpenID Connect moderno hacia el Portal de Trazabilidad.
- **Scripts Bash imperativos:** Descartados por falta de idempotencia nativa y mayor costo de mantenimiento entre tres integrantes.

## Consecuencias

- **Positivas:** Despliegue 100% reproducible, validado con pruebas de humo automatizadas (`tests/smoke_tests.sh`), cero contraseñas en texto plano en Git y base lista para que las sedes Coatepec, Córdoba, Huatusco y Nube consuman DNS y SSO.
- **Compromisos (Trade-offs):** Se utiliza un certificado TLS autofirmado en laboratorio (requiere `-k` o instalar la CA interna en clientes) y `dnssec-validation no` + `forward only` en BIND9 para evitar fallos de cadena DNSSEC bajo VirtualBox NAT.