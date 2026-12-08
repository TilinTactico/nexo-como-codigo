# ADR-03: Almacenamiento Redundante (RAID 1 / NAS) y Correo Autenticado en Sede Coatepec

- **Estado:** Aceptado
- **Sede / Host:** Coatepec (`coa-sto01` — `10.10.20.10`)
- **Autor:** Integrante B (Sede Coatepec)

## Contexto

La sede Coatepec requiere centralizar el almacenamiento compartido para clientes Windows y Linux de la red interna `10.10.0.0/16` con tolerancia a fallos de disco y respaldos automatizados, además de proveer un servidor de correo interno (`mail.sierraverde.test`) para notificaciones de monitoreo (Zabbix) y mensajería con autenticación criptográfica sobre el dominio `sierraverde.test`.

## Decisión

1. **Almacenamiento con RAID 1 y NAS (`coatepec_storage`):**
   - Configurar un arreglo RAID 1 por software (`/dev/md0`) con `mdadm` sobre dos discos dedicados de 2 GB (`/dev/sdb` y `/dev/sdc`), formateado en `ext4` y montado de forma persistente por UUID en `/srv/nas`.
   - Exponer `/srv/nas/compartido` simultáneamente mediante **Samba** (acceso autenticado con credencial cifrada en Ansible Vault `vault_nas_smb_pass`) y **NFSv4** para la subred `10.10.0.0/16`.
   - Programar un script diario en `cron` (`/usr/local/bin/nexo-backup.sh`, 02:00 hrs) que empaqueta el directorio compartido en `/srv/nas/respaldos` con retención de 7 días.

2. **Servidor de Correo y Autenticación (`coatepec_mail`):**
   - Implementar **Postfix** (SMTP puerto 25) y **Dovecot** (IMAP puerto 143 y autenticación SASL) con buzón `Maildir/` para la cuenta de alertas `zabbix@sierraverde.test` (`vault_smtp_zabbix_pass`).
   - Integrar **OpenDKIM** (puerto local `8891`) con llaves RSA de 2048 bits (`selector: mail`), generación automática de registros `MX`, `SPF`, `DMARC` y `DKIM`, y resolución interna mediante `libunbound` reenviando consultas `.test` al DNS autoritativo de Xalapa (`10.10.10.10`).

## Consecuencias

- **Positivas:** Tolerancia a la pérdida de un disco físico sin caída del servicio NAS, despliegue 100 % idempotente con Ansible, gestión segura de secretos con Vault y firmas DKIM verificables de extremo a extremo contra BIND9.
- **Consideraciones:** Al utilizar el TLD reservado `.test` (RFC 6761), `libunbound` requiere `local-zone: "test." nodefault` y `domain-insecure: "test"` para resolver registros `TXT` de DKIM sin rechazarlos por falta de cadena DNSSEC raíz.
