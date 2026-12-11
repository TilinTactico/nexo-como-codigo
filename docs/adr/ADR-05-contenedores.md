# ADR-05: Estrategia de Contenedores y Servicios Contenedorizados

- **Estado:** Aceptado
- **Fecha:** 9 de diciembre de 2026
- **Responsable:** Jesús Onofre Rodríguez Cortés (Integrante A) — en coordinación con Integrante C (Huatusco / Nube)
- **Capa tecnológica:** Contenedores

## 1. Contexto

El proyecto *NEXO como Código* exige desplegar al menos tres servicios en contenedores dentro de las máquinas virtuales locales y en la nube pública, garantizando reconstrucción automatizada desde cero, baja sobrecarga de memoria en un laboratorio de 16 GB de RAM y portabilidad entre el entorno local (Debian 12/13) y la instancia en Azure (Debian 13).

## 2. Opciones consideradas

1. **Docker Engine + Docker Compose (v2):** Despliegue declarativo por servicio mediante archivos `docker-compose.yml` gestionados desde Ansible (`community.docker`).
2. **Podman + Quadlet/Compose:** Motor sin demonio (*rootless*) nativo en distribuciones Linux modernas.
3. **k3s (Kubernetes ligero):** Orquestador ligero distribuido para gestionar cargas contenedorizadas entre nodos.

## 3. Criterios de comparación

| Criterio | Docker + Compose | Podman | k3s |
| :--- | :--- | :--- | :--- |
| Curva de automatización con Ansible | Muy alta madurez (`community.docker`) | Buena, pero con diferencias de red/systemd en Debian 13 | Requiere manifiestos extra, Ingress y gestión de clúster |
| Consumo de RAM en laboratorio | Bajo | Bajo | Medio-alto (plano de control + etcd/sqlite por nodo) |
| Resolución DNS interna entre servicios | Nativa en redes bridge de Compose (p. ej. `zabbix-agent2`) | Requiere configuración adicional de `aardvark-dns` | Nativa (CoreDNS), sobredimensionada para el alcance |
| Velocidad de reconstrucción (RTO) | Rápida (`docker compose up -d`) | Rápida | Moderada (arranque de control plane y pods) |
| Compatibilidad con imágenes oficiales | Estándar de referencia para Keycloak, Zabbix y PostgreSQL | Alta, con ajustes puntuales de permisos *rootless* | Estándar, con mayor complejidad operativa |

## 4. Decisión

Se adopta **Docker Engine con Docker Compose** gestionado desde Ansible como plataforma estándar de contenedores para los servicios de aplicación, identidad y monitoreo.

### ¿Qué servicios se contenedorizan y cuáles no, y por qué?

**Servicios contenedorizados (cumpliendo y superando el mínimo de 3):**
- **Keycloak (`xal-id01`):** Empaquetar el proveedor de identidad OIDC/SAML evita conflictos de versiones de JVM/Java en Debian 12 y permite reconstruir el contenedor manteniendo el estado y la configuración declarativa.
- **Stack de Zabbix 7.2 (`hua-mon01`: server, web, base de datos y `zabbix-agent2`):** Aísla sus dependencias de PHP, servidor web y motor de base de datos, y permite resolver el agente local por DNS interno de Docker (`zabbix-agent2`) sin depender de IPs efímeras.
- **Portal de Trazabilidad Flask y PostgreSQL (`cld-app01` en Azure):** Encapsula la aplicación web, sus dependencias Python y la base de datos de lotes, facilitando pruebas, respaldo lógico (`pg_dump`) y redespliegue reproducible en la nube.

**Servicios mantenidos de forma nativa en el sistema operativo (no contenedorizados):**
- **BIND9 DNS y OpenLDAP (`xal-id01`), Postfix/Dovecot/OpenDKIM y RAID `mdadm` + NFS/Samba (`coa-sto01`):** Dependen directamente de dispositivos de bloque virtuales (RAID), sockets del kernel, permisos POSIX del sistema y arranque temprano de red.
- **WireGuard (`hua-mon01` y `cld-app01`) y agentes de host (`zabbix-agent`):** Requieren acceso directo a la pila de red y métricas del sistema anfitrión.
- **Nodo Windows Server 2025 (`cor-win01`):** Opera como máquina virtual nativa administrada vía WinRM por Ansible.

## 5. Consecuencias aceptadas

- **Positivas:** Despliegue idempotente y uniforme en local y nube; imágenes versionadas que eliminan el problema de "en mi máquina funcionaba"; rápida recuperación ante fallos de contenedor durante un simulacro.
- **Negativas / compensaciones:** No se cuenta con auto-escalado horizontal ni alta disponibilidad multi-nodo como en Kubernetes; además, se requiere fijar nombres DNS de servicio en Compose (como `zabbix-agent2`) porque las IPs internas de la red bridge pueden cambiar tras recrear el stack.

## 6. Fuentes consultadas

- Documentación oficial de Docker Compose: https://docs.docker.com/compose/
- Documentación de Ansible `community.docker`: https://docs.ansible.com/ansible/latest/collections/community/docker/
- Imágenes oficiales de Keycloak, Zabbix 7.2 y PostgreSQL en Docker Hub / Quay.io.

---

**Firma del responsable:** Jesús Onofre Rodríguez Cortés — Integrante A
