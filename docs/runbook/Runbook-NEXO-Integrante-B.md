# Runbook de Recuperación — Sede Coatepec (`coa-sto01`)

- **Responsable:** Yazmín Rodríguez Salazar (Integrante B)
- **Nodo:** `coa-sto01.sierraverde.test` (`10.10.20.10`, red interna `nexo-net`)
- **Roles Ansible:** `common`, `coatepec_mail`, `coatepec_storage`, `zabbix_agent` (y `backup_trazabilidad` en `hua-mon01`)
- **Pruebas automatizadas:** `./tests/smoke_tests_coatepec.sh` (16 verificaciones)

---

## Resumen de RTO por escenario

| Escenario de falla | Detección principal | Recuperación por código | RTO estimado / medido |
| :--- | :--- | :--- | :--- |
| Caída o deriva de correo (Postfix, Dovecot, OpenDKIM) | Zabbix (`coa-sto01` / alertas SMTP) y `smoke_tests_coatepec.sh` | `ansible-playbook site.yml --limit coatepec` | 2 – 3 min |
| Fallo de montaje o permisos NAS (NFS / Samba) | Zabbix (`hua-mon01` / `cor-win01`) y `exportfs -v` | `ansible-playbook site.yml --limit coatepec,huatusco,cordoba` | 2 – 4 min |
| Degradación o falla de disco en RAID 1 (`mdadm`) | Alerta Zabbix / `cat /proc/mdstat` (`[2/1] [U_]`) | Reincorporación por Ansible o reconstrucción con Vagrant + Ansible | 3 – 8 min |
| Pérdida total de la VM `coa-sto01` | Zabbix (`host unreachable`) | `vagrant up coa-sto01` + `ansible-playbook site.yml --limit coatepec` | 6 – 10 min |
| Pérdida de datos en PostgreSQL (`trazabilidad`) | Portal en nube / consulta tabla `lotes` | `ansible-playbook restore_trazabilidad.yml` (`blob` o `nas`) | 2 – 5 min |

---

## Escenario 1: Caída o deriva en Correo Electrónico (`sierraverde.test`)

### 1.1 Detección
- **En Zabbix (`hua-mon01`):** servicios `postfix`, `dovecot` u `opendkim` caídos, puertos TCP `25`, `143` u `8891` sin escucha o fallo en envío de alertas SMTP.
- **Desde `ctl-nexo01`:**
```bash
cd ~/nexo-como-codigo
bash tests/smoke_tests_coatepec.sh
```

### 1.2 Reconstrucción exclusiva con código
Reaplicar de forma idempotente el rol `coatepec_mail` para restaurar Postfix, Dovecot, OpenDKIM (resolución interna hacia `10.10.10.10`) y permisos de llaves:
```bash
cd ~/nexo-como-codigo/ansible
ansible-playbook site.yml --limit coatepec --vault-password-file ~/.nexo_vault_pass
```

### 1.3 Verificación de envío, recepción y firma DKIM
```bash
cd ~/nexo-como-codigo/ansible
ansible coatepec -b -m command -a "systemctl is-active postfix dovecot opendkim" --vault-password-file ~/.nexo_vault_pass
ansible coatepec -b -m shell -a "echo 'Verificacion Runbook B' | mail -s 'Test DKIM Coatepec' zabbix@sierraverde.test && sleep 2 && ls -lt /home/zabbix/Maildir/new/ | head -n 5" --vault-password-file ~/.nexo_vault_pass
ansible coatepec -b -m shell -a 'LATEST=$(ls -1t /home/zabbix/Maildir/new/* | head -n 1) && grep -E "^(From:|Subject:|DKIM-Signature:)" "$LATEST"' --vault-password-file ~/.nexo_vault_pass
```
**Criterio de éxito:** los tres servicios en `active`, correo entregado en `/home/zabbix/Maildir/new/` y encabezado `DKIM-Signature:` presente con selector `mail`.

---

## Escenario 2: Fallo de Almacenamiento NAS (NFS y Samba/SMB)

### 2.1 Detección
- **Clientes Linux (`hua-mon01`):** error `Permission denied` al copiar respaldos como `root` en `/srv/nas/compartido/backups-trazabilidad` o NFS desmontado.
- **Cliente Windows (`cor-win01`):** pérdida de acceso o permisos en la unidad `N:` (TCP `445`).
- **Desde `ctl-nexo01`:**
```bash
cd ~/nexo-como-codigo/ansible
ansible coatepec -b -m shell -a "systemctl is-active smbd nfs-kernel-server && exportfs -v" --vault-password-file ~/.nexo_vault_pass
```

### 2.2 Reconstrucción exclusiva con código
Reaplicar `coatepec_storage` en `coa-sto01` (asegura `no_root_squash`, ejecuta `exportfs -ra` y valida Samba con `nasuser`) y remontar clientes en Huatusco y Córdoba. El rol `huatusco_mon` monta NFSv4.2 en modo no bloqueante (`soft,timeo=30,retrans=2,_netdev,nofail`) y ejecuta tareas preventivas que detectan montajes `hard` u obsoletos (`Stale file handle` / `ESTALE`) para forzar `umount -f` / `umount -f -l` automáticamente antes de remontar:
```bash
cd ~/nexo-como-codigo
make sync-config LIMIT=coatepec,huatusco,cordoba
```

### 2.3 Verificación
```bash
cd ~/nexo-como-codigo
bash tests/smoke_tests_coatepec.sh
cd ansible
ansible huatusco -b -m command -a "mountpoint /srv/nas/compartido" --vault-password-file ~/.nexo_vault_pass
```
**Criterio de éxito:** `16 aprobadas | 0 fallidas`, `exportfs -v` muestra `rw,sync,no_subtree_check,no_root_squash` y `/srv/nas/compartido` montado en `hua-mon01` (y `N:` accesible en `cor-win01`).

---

## Escenario 3: Falla de un Disco en el Arreglo RAID 1 (`mdadm`)

### 3.1 Detección
- **En Zabbix (`hua-mon01`):** alerta de degradación del arreglo `/dev/md0` en `coa-sto01`.
- **Desde `ctl-nexo01`:**
```bash
cd ~/nexo-como-codigo/ansible
ansible coatepec -b -m shell -a "cat /proc/mdstat && mdadm --detail /dev/md0 | grep -E 'State :|Active Devices|Failed Devices|/dev/sd'" --vault-password-file ~/.nexo_vault_pass
```
Un arreglo sano muestra `[2/2] [UU]`; uno degradado muestra `[2/1] [U_]` o `[2/1] [_U]`.

### 3.2 Recuperación documentada (sin intervención manual)
- **Caso A — Disco marcado como fallado (`sdc` o `sdb` disponible):** reintegrar el disco remotamente desde `ctl-nexo01`:
```bash
cd ~/nexo-como-codigo/ansible
ansible coatepec -b -m shell -a "mdadm --manage /dev/md0 --remove /dev/sdc || true; mdadm --manage /dev/md0 --add /dev/sdc" --vault-password-file ~/.nexo_vault_pass
```
- **Caso B — Disco virtual destruido o pérdida total de `coa-sto01` (en caliente, sin desmontaje manual previo):** recrear la VM y sus discos con Vagrant y ejecutar `make sync-config`. En `site.yml`, `coatepec_storage` corre antes que `huatusco_mon`, por lo que Ansible purga la caché ARP de `10.10.20.10`, reconstruye RAID/NFS/Samba/correo y limpia automáticamente el montaje NFS obsoleto (`ESTALE`) en `hua-mon01` antes de remontarlo:
```bash
# En el host con VirtualBox / Vagrant:
cd infra/local
vagrant destroy -f coa-sto01
vagrant up coa-sto01

# Desde ctl-nexo01:
cd ~/nexo-como-codigo
make sync-config
```

### 3.3 Verificación
```bash
cd ~/nexo-como-codigo/ansible
ansible coatepec -b -m shell -a "cat /proc/mdstat && df -h /srv/nas" --vault-password-file ~/.nexo_vault_pass
cd ~/nexo-como-codigo
bash tests/smoke_tests_coatepec.sh
```
**Criterio de éxito:** `md0 : active raid1` en `[2/2] [UU]`, `/srv/nas` montado por UUID y `16 aprobadas | 0 fallidas`.

---

## Escenario 4: Respaldos y Restauración de PostgreSQL (`trazabilidad`)

La política de respaldos automáticos de doble destino (**Fase 7**, rol `backup_trazabilidad` en `hua-mon01` por túnel WireGuard `10.10.99.2:5432`) guarda copias verificadas con `gzip -t` y `sha256sum` en:
1. **NAS local de Coatepec:** `/srv/nas/compartido/backups-trazabilidad/` (retención de 7 días).
2. **Azure Blob Storage:** cuenta `stnexobackups`, contenedor privado `backups-trazabilidad`.

El procedimiento detallado está en [restauracion-postgresql.md](restauracion-postgresql.md). Comandos rápidos desde `ctl-nexo01`:

```bash
cd ~/nexo-como-codigo/ansible

# Respaldo manual inmediato (NAS + Azure Blob)
ansible huatusco -b -m command -a "/usr/local/bin/nexo-pg-backup.sh" --vault-password-file ~/.nexo_vault_pass

# Restauración verificada desde Azure Blob (filtro sed de transaction_timeout + psql -X)
ansible-playbook restore_trazabilidad.yml -e "restore_source=blob" -e "restore_file=latest" --vault-password-file ~/.nexo_vault_pass

# Restauración verificada desde NAS Coatepec
ansible-playbook restore_trazabilidad.yml -e "restore_source=nas" -e "restore_file=latest" --vault-password-file ~/.nexo_vault_pass
```

**Criterio de éxito:** restauración limpia sobre PostgreSQL 16 con los registros íntegros en la tabla `lotes` (`café`, `caña`, `maíz`).
