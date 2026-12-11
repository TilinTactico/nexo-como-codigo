# Cierre de Azure — Evidencia de destrucción y costos

**Fecha de cierre:** 10 de diciembre de 2026, 21:35 CST
**Responsable:** Integrante C (Khristian Pommier Gómez)
**Suscripción:** Azure for Students (`2871ef4d-a540-42a4-a72d-67156c0f837c`)
**Región:** northcentralus

## Destrucción de recursos

Comando ejecutado en `ctl-nexo01` desde `infra/cloud`:

```bash
time tofu destroy
```

**Resultado:** `Destroy complete! Resources: 10 destroyed.`
**Tiempo medido:** 2m 44s (real 2m44.049s)

Recursos destruidos (10):

| Recurso | Tipo |
| :--- | :--- |
| `cld-app01` | VM Linux (Standard_B2as_v2, Debian 13) |
| `nic-cld-app01` | Network Interface |
| `nsg-cld-app01` | Network Security Group |
| `pip-cld-app01` | Public IP (135.232.188.153) |
| `vnet-nexo-cloud` | Virtual Network (10.20.1.0/24) |
| `snet-cld-app01` | Subnet |
| `stnexobackups` | Storage Account |
| `backups-trazabilidad` | Blob Container |
| `rg-nexo` | Resource Group |
| (asociación NIC-NSG) | NIC-NSG Association |

## Verificación de 0 recursos activos

Comando:

```bash
az resource list --output table
```

Resultado: solo queda `NetworkWatcher_northcentralus` (en `NetworkWatcherRG`), un servicio que Azure crea automáticamente en cada región. **No es un recurso de NEXO.** Los 10 recursos del proyecto (`rg-nexo`) están en **0**.

## Costos finales (diciembre 2026)

Captura del portal de Azure for Students (Cost Management > Análisis de costos, dic. 2026), tomada el 10 de diciembre de 2026 a las 21:37 CST, después de la destrucción:

| Concepto | Costo (USD) |
| :--- | :--- |
| Virtual Machines (cld-app01) | $6.53 |
| Virtual Network | $0.45 |
| Storage (stnexobackups) | $0.37 |
| Bandwidth | <$0.01 |
| **Total real (dic. 2026)** | **$7.35** |

- Crédito de Azure for Students: $100.00
- Costo total del proyecto: $7.35
- Crédito restante aproximado: $92.65

El costo ya no aumenta: la infraestructura de Azure está destruida.
