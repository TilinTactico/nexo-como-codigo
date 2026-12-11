# ADR-01: Aprovisionamiento del laboratorio con Vagrant y VirtualBox

- **Estado:** Aceptado
- **Fecha:** 6 de diciembre de 2026
- **Responsable:** Khristian Pommier Gómez (Integrante C)
- **Ámbito:** Aprovisionamiento de las VMs del laboratorio (Xalapa, Coatepec, Córdoba, Huatusco) y del nodo de control.

## Contexto

El proyecto debe levantar desde código un laboratorio con al menos un nodo Debian 13 y un nodo Windows Server 2025, más el nodo de control de Ansible, sobre el equipo Linux disponible (VirtualBox). Las VMs deben vivir en una red interna `10.10.0.0/16` con IPs fijas por sede, con salida a internet solo por NAT, y el repositorio debe ser la única fuente de verdad: nada de VMs creadas a mano en la interfaz gráfica. El nodo de control (`ctl-nexo01`) se entregó como VM ya construida; las cuatro VMs de sede se aprovisionan desde el `Vagrantfile`.

## Opciones consideradas

### A. Vagrant + VirtualBox en el host Linux (elegida)

Un `Vagrantfile` en `infra/local/` define las cuatro VMs de sede con su caja, RAM, CPU, red interna `nexo-net` y NAT. `vagrant up` levanta todo el laboratorio y `vagrant destroy` lo borra.

### B. Creación manual de las VMs en la interfaz de VirtualBox

Sin código: cada integrante crearía su VM a mano. Rápido al inicio, pero imposible de reproducir, de versionar y de revisar en un PR; el curso exige aprovisionamiento como código.

### C. Hipervisor dedicado (Proxmox VE / KVM + Terraform) o nube pública para todo el laboratorio

Proxmox o KVM con Terraform darían más control, pero exigen dedicar el equipo al hipervisor o aprender otra herramienta, y el equipo ya tenía VirtualBox funcionando. Llevar todo el laboratorio a la nube pública se descartó por costo y porque la red interna `10.10.0.0/16` y el aislamiento del laboratorio son requisitos del diseño; solo el portal de trazabilidad (`cld-app01`) vive en la nube.

## Criterios de comparación

Reproducibilidad desde código, costo cero, hardware disponible, experiencia del equipo, soporte de Windows Server 2025, red interna aislada y tiempo disponible.

## Decisión

- Aprovisionar las cuatro VMs de sede con **Vagrant + VirtualBox** (`infra/local/Vagrantfile`), con IPs fijas en `nexo-net` (10.10.0.0/16) y NAT para salida a internet.
- Cajas: `bento/debian-12` para `xal-id01` y `coa-sto01`, y `bento/debian-13` para `hua-mon01`; `gusztavvargadr/windows-server-2025-standard` fijada a la versión `2601.0.0` para `cor-win01` (la `2607.0.0` devolvió 404 al descargar).
- Direccionamiento fijo por sede: Xalapa `10.10.10.10`, Coatepec `10.10.20.10`, Córdoba `10.10.30.10`, Huatusco `10.10.40.10`; nodo de control `10.10.10.5`; nube `10.10.99.2` por VPN.
- `ctl-nexo01` es el nodo de control de Ansible (VM entregada, no definida en el `Vagrantfile`); la configuración se hace con Ansible (`site.yml` como único punto de entrada, roles por sede, idempotencia obligatoria) y los secretos viven en Ansible Vault, nunca en el repo.

### Respuestas a las preguntas clave de la capa

- **¿Declarativo o imperativo?** Declarativo en ambos planos: `infra/local/Vagrantfile` declara el estado deseado de las cuatro VMs locales (box, RAM, vCPU, discos virtuales RAID, red `nexo-net` y reenvíos NAT `8443`/`8080`), mientras que `infra/cloud/*.tf` declara con OpenTofu los 10 recursos de Azure (`rg-nexo`, VNet, NSG, `cld-app01` y `stnexobackups`). Los bloques `shell` del `Vagrantfile` se limitan a inyectar de forma idempotente la llave SSH de `ctl-nexo01`.
- **¿Dónde vive el estado?** Fuera del repositorio Git (excluido en `.gitignore`): el estado de VirtualBox/Vagrant vive localmente en `infra/local/.vagrant/` del equipo anfitrión, y el estado de OpenTofu (`infra/cloud/terraform.tfstate`) reside en el nodo de control `ctl-nexo01` para evitar exponer metadatos sensibles o generar conflictos de estado entre integrantes.
- **¿Sirve para el laboratorio y para la nube?** Se optó por dividir herramientas por plano para aprovechar su soporte nativo: **Vagrant** aprovisiona el laboratorio local en VirtualBox (`make provision-local`) y **OpenTofu** (`hashicorp/azurerm` 5.16.0) aprovisiona la nube pública en Azure (`make provision-cloud`), ambos orquestados bajo un único punto de entrada en el `Makefile` (`make up` y `make destroy`).

## Consecuencias aceptadas

- **Positivas:** el laboratorio se levanta y se destruye con un comando, queda versionado en Git y se revisa por PR; Windows y Linux conviven en el mismo `Vagrantfile`.
- **Negativas / riesgos:**
  - Las redes internas de VirtualBox no tienen DHCP: las IPs fijas de las cuatro sedes se asignan declarativamente desde el `Vagrantfile` (`private_network`), mientras que `ctl-nexo01` (`10.10.10.5`) se entregó preconfigurado.
  - El registro de Vagrant Cloud deja de servir cajas el 31 de diciembre de 2026: las cajas deben quedar descargadas/cacheadas antes de esa fecha.
  - La disponibilidad de versiones de la caja de Windows varía (la `2607.0.0` no se pudo descargar); la versión queda fijada en el `Vagrantfile`.
  - Windows se gestiona por WinRM (sin SSH) y exige `ansible_become=false` porque `sudo` no aplica.
  - Todo el laboratorio depende de un solo host físico, con RAM limitada (por ejemplo, `hua-mon01` tiene 1.9 GiB), así que los servicios van ajustados a la baja.

## Fuentes consultadas

- Guía de Arranque del equipo NEXO como Código y documento del proyecto integrador (Administración Avanzada de Servicios, Dr. Juan Carlos Jiménez Márquez).
- Documentación de Vagrant (boxes, `Vagrantfile`, redes internas) y de VirtualBox (red interna, NAT).
- Registro de Vagrant Cloud (fin de servicio de cajas: 31 de diciembre de 2026).
- Línea base del proyecto (Gemini) y pruebas reales de aprovisionamiento del 6 de diciembre de 2026.

---
Firmado: Khristian Pommier Gómez, Integrante C.
