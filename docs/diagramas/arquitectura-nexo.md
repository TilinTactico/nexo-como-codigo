# Diagrama de Arquitectura y Red — NEXO como Código

Representación lógica de las cuatro sedes corporativas en `nexo-net` (`10.10.0.0/16`), el enlace cifrado WireGuard (`10.10.99.0/24`) hacia Microsoft Azure y el flujo de respaldos hacia Azure Blob Storage.

```mermaid
flowchart LR
    CTL["ctl-nexo01<br/>Control Ansible + Vault"]

    subgraph ONPREM["Laboratorio Local VirtualBox — nexo-net (10.10.0.0/16)"]
        XAL["xal-id01 (10.10.10.10)<br/>BIND9 | OpenLDAP<br/>Keycloak 26 + Nginx TLS"]
        COA["coa-sto01 (10.10.20.10)<br/>Postfix / Dovecot / Roundcube<br/>NAS NFS + Samba"]
        COR["cor-win01 (10.10.30.10)<br/>Windows Server 2025<br/>Unidad N: + Zabbix Agent"]
        HUA["hua-mon01 (10.10.40.10)<br/>Zabbix 7.2 (SAML) + PostgreSQL<br/>WireGuard Hub (10.10.99.1)"]
    end

    subgraph CLOUD["Microsoft Azure (OpenTofu)"]
        CLD["cld-app01 (WG 10.10.99.2)<br/>Portal Flask (OIDC + PKCE)<br/>Nginx HTTPS + Zabbix Agent"]
        BLOB["Azure Blob Storage<br/>stnexobackups / backups-trazabilidad"]
    end

    CTL -->|SSH / WinRM| XAL & COA & COR & HUA & CLD
    HUA <==>|WireGuard UDP 51820<br/>10.10.99.0/24 ↔ 10.10.0.0/16| CLD
    HUA -->|pg_dump NFS| COA
    HUA -->|pg_dump HTTPS TLS 1.2| BLOB
    HUA -->|Alertas SMTP| COA
    COR -->|SMB N:| COA
    COA & COR & HUA & CLD -.->|DNS / LDAP / SSO| XAL
```
