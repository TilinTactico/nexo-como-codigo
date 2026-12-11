# Diagrama de Arquitectura y Red — NEXO como Código

Representación lógica de las cuatro sedes corporativas en `nexo-net` (`10.10.0.0/16`), el enlace cifrado WireGuard (`10.10.99.0/24`) hacia Microsoft Azure (`northcentralus`), el monitoreo centralizado en Zabbix 7.2 y el flujo de respaldos hacia Coatepec y Azure Blob Storage.

```mermaid
%%{init: {'flowchart': {'htmlLabels': false}}}%%
flowchart LR
    CTL["ctl-nexo01<br/>10.10.10.5<br/>Control Ansible + Vault"]

    subgraph ONPREM["Laboratorio Local VirtualBox — nexo-net (10.10.0.0/16)"]
        XAL["xal-id01 (10.10.10.10)<br/>Debian 12 | BIND9 | OpenLDAP<br/>Keycloak 26 + Nginx (NAT 8443)"]
        COA["coa-sto01 (10.10.20.10)<br/>Debian 12 | Postfix/Dovecot/DKIM<br/>RAID 1 (md0) + NAS NFS/SMB"]
        COR["cor-win01 (10.10.30.10)<br/>Windows Server 2025<br/>Unidad N: (NexoMountNAS) + Zabbix"]
        HUA["hua-mon01 (10.10.40.10)<br/>Debian 13 | Zabbix 7.2 (NAT 8080)<br/>WireGuard (10.10.99.1) + Backup"]
    end

    subgraph CLOUD["Microsoft Azure — northcentralus (OpenTofu)"]
        CLD["cld-app01 (WG 10.10.99.2)<br/>Debian 13 | Portal Flask (OIDC)<br/>PostgreSQL 16 + Nginx + Zabbix"]
        BLOB["Azure Blob Storage<br/>stnexobackups<br/>backups-trazabilidad"]
    end

    CTL -->|SSH / WinRM| XAL & COA & COR & HUA & CLD
    HUA <==>|WireGuard UDP 51820<br/>10.10.99.0/24 ↔ 10.10.0.0/16| CLD
    HUA -->|pg_dump NFS| COA
    HUA -->|pg_dump HTTPS| BLOB
    HUA -->|Alertas SMTP| COA
    XAL & COA & COR & CLD -->|Métricas Zabbix| HUA
    COR -->|SMB N:| COA
    COA & COR & HUA & CLD -.->|DNS / LDAP / SSO| XAL
```