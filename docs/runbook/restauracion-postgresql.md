# Runbook: Respaldo y Restauración de PostgreSQL (`trazabilidad`)

## 1. Arquitectura de respaldos (doble destino)
- **Nodo ejecutor:** `hua-mon01` (`10.10.40.10` / WireGuard `10.10.99.1`), sin exponer el puerto `5432` a internet.
- **Origen:** PostgreSQL en `cld-app01` (`10.10.99.2:5432`), BD `trazabilidad`, usuario `portal`.
- **Destino 1 (NAS Coatepec):** `/srv/nas/compartido/backups-trazabilidad/` en `coa-sto01` (retención 7 días + SHA-256).
- **Destino 2 (Azure Blob):** cuenta `stnexobackups`, contenedor privado `backups-trazabilidad` (`vault_blob_connection_string`).
- **Programación:** `cron` diario a las `01:30` hrs (`/usr/local/bin/nexo-pg-backup.sh`).

## 2. Respaldo manual inmediato (desde `ctl-nexo01`)
```bash
cd ~/nexo-como-codigo/ansible
ansible huatusco -b -m command -a "/usr/local/bin/nexo-pg-backup.sh" --vault-password-file ~/.nexo_vault_pass
```

## 3. Restaurar base de datos (Simulacro / Recuperación)

### Desde Azure Blob Storage (más reciente)
```bash
cd ~/nexo-como-codigo/ansible
ansible-playbook restore_trazabilidad.yml -e "restore_source=blob" -e "restore_file=latest" --vault-password-file ~/.nexo_vault_pass
```

### Desde NAS local de Coatepec (más reciente)
```bash
cd ~/nexo-como-codigo/ansible
ansible-playbook restore_trazabilidad.yml -e "restore_source=nas" -e "restore_file=latest" --vault-password-file ~/.nexo_vault_pass
```

## 4. Prueba verificada de borrado y recuperación
1. Ejecutar `nexo-pg-backup.sh` para generar un respaldo fresco.
2. En `hua-mon01`, borrar el lote de prueba (`maíz`):
```bash
sudo bash -c 'source /etc/nexo-backup/backup.env && psql -h "$PG_HOST" -p "$PG_PORT" -U "$PG_USER" -d "$PG_DB" -c "DELETE FROM lotes WHERE producto = '\''maíz'\''; SELECT * FROM lotes;"'
```
3. Ejecutar `restore_trazabilidad.yml` con `restore_source=blob` (o `nas`).
4. Confirmar en la salida que los 3 registros (`café`, `caña`, `maíz`) aparecen de nuevo en `lotes`.
