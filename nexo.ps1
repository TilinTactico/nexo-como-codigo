[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet(
        "help",
        "status",
        "lint",
        "up",
        "provision-local",
        "provision-cloud",
        "configure",
        "sync",
        "test",
        "rebuild",
        "pause-cloud",
        "pause-local",
        "start-cloud",
        "destroy-cloud",
        "destroy",
        "ping",
        "smb",
        "storage",
        "iam",
        "mail",
        "vpn",
        "zabbix",
        "portal",
        "backup",
        "vault"
    )]
    [string]$Action = "help",

    [string]$Node = "",

    [object]$Limit = "",

    [switch]$Suspend,

    [switch]$Mask,

    [string]$VaultFile = "",

    [string]$CtlSsh = "ctl-nexo01",

    [string]$RepoPath = "~/nexo-como-codigo",

    [string]$LocalInfraRel = "infra/local",

    [string]$CloudRg = "rg-nexo",

    [string]$CloudVm = "cld-app01"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path $PSScriptRoot).Path
$LocalInfraPath = Join-Path $RepoRoot $LocalInfraRel

function Write-Step {
    param([string]$Message)
    Write-Host "`n>>> $Message" -ForegroundColor Cyan
}

function Write-Ok {
    param([string]$Message)
    Write-Host "[OK] $Message" -ForegroundColor Green
}

function Invoke-Local {
    param(
        [Parameter(Mandatory = $true)]
        [string[]]$FilePathAndArgs,
        [string]$WorkingDirectory = $RepoRoot
    )
    Push-Location $WorkingDirectory
    try {
        $exe = $FilePathAndArgs[0]
        $cmdArgs = @()
        if ($FilePathAndArgs.Count -gt 1) {
            $cmdArgs = $FilePathAndArgs[1..($FilePathAndArgs.Count - 1)]
        }
        & $exe @cmdArgs
        if ($LASTEXITCODE -ne 0) {
            throw "El comando local '$exe' falló con código $LASTEXITCODE."
        }
    }
    finally {
        Pop-Location
    }
}

function Invoke-Vagrant {
    param([string[]]$VagrantArgs)
    if (-not (Test-Path (Join-Path $LocalInfraPath "Vagrantfile"))) {
        throw "No se encontró Vagrantfile en '$LocalInfraPath'."
    }
    $cmd = @("vagrant") + $VagrantArgs
    Invoke-Local -FilePathAndArgs $cmd -WorkingDirectory $LocalInfraPath
}

function Invoke-Ctl {
    param(
        [Parameter(Mandatory = $true)]
        [string]$RemoteCommand,
        [string]$Description = ""
    )
    if ($Description) {
        Write-Step $Description
    }
    $cleanRemote = $RemoteCommand -replace "`r`n", "`n"
    $fullCmd = "cd $RepoPath || exit 1`n$cleanRemote"
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($fullCmd))
    & ssh $CtlSsh "bash -lc 'source <(echo $b64 | base64 -d)'"
    if ($LASTEXITCODE -ne 0) {
        throw "El comando remoto en '$CtlSsh' falló con código $LASTEXITCODE."
    }
}

function Show-Help {
    @"
NEXO como Código — Orquestador unificado desde Windows

Uso:
  .\nexo.ps1 <accion> [-Node <vm>] [-Limit <filtro>] [-Suspend] [-Mask] [-VaultFile <ruta>]

Ciclo de vida y despliegue:
  help              Muestra esta ayuda
  status            Estado de VMs locales (Vagrant) y Azure (cld-app01)
  lint              Valida sintaxis de Ansible y pre-commit/gitleaks
  up                Levanta local, despliega nube/configuración y corre pruebas
  provision-local   Ejecuta 'vagrant up' en el laboratorio local (acepta -Node)
  provision-cloud   Ejecuta 'make provision-cloud' en ctl-nexo01
  configure         Ejecuta 'make configure' en ctl-nexo01
  sync              Ejecuta 'make sync-config' (acepta -Limit <host/grupo>)
  test              Ejecuta pruebas de humo (Xalapa 10/10 y Coatepec 16/16)
  rebuild           Destruye, levanta y resincroniza un nodo local (-Node <vm>)
  pause-local       Apaga (vagrant halt) o suspende (-Suspend) las VMs locales
  pause-cloud       Desasigna cld-app01 (az vm deallocate) conservando IP y datos
  start-cloud       Inicia cld-app01 (az vm start) y resincroniza túnel WireGuard
  destroy-cloud     Destruye los recursos de Azure vía OpenTofu
  destroy           Destruye recursos en Azure y VMs locales (vagrant destroy -f)

Diagnóstico, servicios y secretos:
  ping              Ping ICMP + Ansible (ping/win_ping) a todos los nodos (acepta -Node)
  smb               Inspecciona Samba en coa-sto01 y unidad N: (NexoMountNAS) en cor-win01
  storage           Revisa RAID 1 (/dev/md0), /srv/nas, exportaciones NFS y montaje en hua-mon01
  iam               Revisa BIND9 (dig), OpenLDAP y contenedores de Keycloak en xal-id01
  mail              Revisa Postfix, Dovecot, OpenDKIM, puertos y cola de correo en coa-sto01
  vpn               Revisa WireGuard (wg show) y conectividad hacia 10.10.99.2 desde hua-mon01
  zabbix            Revisa contenedores Zabbix 7.2 (hua-mon01) y Zabbix Agent 2 + SCM (cor-win01)
  portal            Prueba HTTPS del portal y contenedores Flask/PG16/Nginx en cld-app01
  backup            Lanza respaldo manual de PG16 (NAS + Blob) y lista respaldos recientes
  vault             Muestra los secretos descifrados con Ansible Vault (acepta -Mask y -VaultFile)

Ejemplos:
  .\nexo.ps1 ping
  .\nexo.ps1 ping -Node cor-win01
  .\nexo.ps1 smb
  .\nexo.ps1 storage
  .\nexo.ps1 iam
  .\nexo.ps1 vpn
  .\nexo.ps1 backup
  .\nexo.ps1 vault
  .\nexo.ps1 vault -Mask
"@ | Write-Host
}

function Show-Status {
    Write-Step "Estado de VMs locales (Vagrant):"
    Invoke-Vagrant @("status")

    Write-Step "Estado de Azure ($CloudRg / $CloudVm):"
    $azCmd = "az vm show -g '$CloudRg' -n '$CloudVm' -d --query `"{Estado:powerState, Ip:publicIps}`" -o table 2>/dev/null || echo `"$CloudRg no existe o $CloudVm destruida.`""
    Invoke-Ctl -RemoteCommand $azCmd
}

$sw = [System.Diagnostics.Stopwatch]::StartNew()

switch ($Action) {
    "help" {
        Show-Help
    }

    "status" {
        Show-Status
    }

    "lint" {
        Invoke-Ctl -RemoteCommand "(cd ansible && ansible-playbook site.yml --syntax-check --vault-password-file ~/.nexo_vault_pass) && pre-commit run --all-files" -Description "Validando sintaxis de Ansible y detección de secretos..."
    }

    "provision-local" {
        if ($Node) {
            Invoke-Vagrant @("up", $Node)
        }
        else {
            Invoke-Vagrant @("up")
        }
    }

    "provision-cloud" {
        Invoke-Ctl -RemoteCommand "make provision-cloud" -Description "Aprovisionando infraestructura en Azure..."
    }

    "configure" {
        Invoke-Ctl -RemoteCommand "make configure" -Description "Aplicando roles de Ansible..."
    }

    "sync" {
        $limitStr = if ($Limit -is [System.Array]) { $Limit -join "," } else { [string]$Limit }
        $limitArg = if ($limitStr) { " LIMIT=$limitStr" } else { "" }
        Invoke-Ctl -RemoteCommand "make sync-config$limitArg" -Description "Sincronizando configuración y variables..."
    }

    "test" {
        Invoke-Ctl -RemoteCommand "make test" -Description "Ejecutando pruebas de humo..."
    }

    "rebuild" {
        if (-not $Node) {
            throw "Debes indicar el nodo local con -Node <nombre_vm> (ej. -Node coa-sto01)."
        }
        Write-Step "Reconstruyendo VM local '$Node'..."
        Invoke-Vagrant @("destroy", "-f", $Node)
        Invoke-Vagrant @("up", $Node)
        $limitArg = if ($Limit) {
            $limitStr = if ($Limit -is [System.Array]) { $Limit -join "," } else { [string]$Limit }
            " LIMIT=$limitStr"
        }
        else { "" }
        Invoke-Ctl -RemoteCommand "make sync-config$limitArg" -Description "Resincronizando tras reconstruir '$Node'..."
    }

    "pause-local" {
        $subCmd = if ($Suspend) { "suspend" } else { "halt" }
        if ($Node) {
            Write-Step "Ejecutando 'vagrant $subCmd' en '$Node'..."
            Invoke-Vagrant @($subCmd, $Node)
        }
        else {
            Write-Step "Ejecutando 'vagrant $subCmd' en las 4 VMs locales..."
            Invoke-Vagrant @($subCmd)
        }
    }

    "pause-cloud" {
        Invoke-Ctl -RemoteCommand "az vm deallocate -g '$CloudRg' -n '$CloudVm'" -Description "Desasignando VM '$CloudVm' en Azure..."
    }

    "start-cloud" {
        Invoke-Ctl -RemoteCommand "az vm start -g '$CloudRg' -n '$CloudVm' && make sync-config LIMIT=cloud,huatusco" -Description "Iniciando VM '$CloudVm' y sincronizando túnel..."
    }

    "destroy-cloud" {
        Invoke-Ctl -RemoteCommand "tofu -chdir=infra/cloud destroy -auto-approve" -Description "Destruyendo recursos de Azure..."
    }

    "destroy" {
        Invoke-Ctl -RemoteCommand "tofu -chdir=infra/cloud destroy -auto-approve || true" -Description "Destruyendo recursos de Azure..."
        Write-Step "Destruyendo VMs locales en Vagrant..."
        Invoke-Vagrant @("destroy", "-f")
    }

    "up" {
        Invoke-Vagrant @("up")
        Invoke-Ctl -RemoteCommand "make deploy-all" -Description "Desplegando nube y aplicando configuración..."
        Invoke-Ctl -RemoteCommand "make test" -Description "Ejecutando pruebas de humo..."
    }

    "ping" {
        if ($Node) {
            if ($Node -notmatch '^[a-zA-Z0-9._,-]+$') {
                throw "Nombre de nodo inválido: '$Node'."
            }
            if ($Node -match '^(cor-win01|cordoba)$') {
                $cmd = "cd ansible && ansible '$Node' -m ansible.windows.win_ping --vault-password-file ~/.nexo_vault_pass"
            }
            else {
                $cmd = (@(
                    'CLOUD_IP=$(tofu -chdir=infra/cloud output -raw public_ip 2>/dev/null || true)'
                    'EXTRA=()'
                    '[ -n "$CLOUD_IP" ] && EXTRA=(-e "cloud_public_ip=$CLOUD_IP")'
                    "cd ansible && ANSIBLE_HOST_KEY_CHECKING=False ansible '$Node' -m ping `"`${EXTRA[@]}`" --vault-password-file ~/.nexo_vault_pass"
                ) -join "`n")
            }
            Invoke-Ctl -RemoteCommand $cmd -Description "Probando conectividad Ansible hacia '$Node'..."
        }
        else {
            $cmd = (@(
                'echo "=== 1. Ping ICMP red local (nexo-net) ==="'
                'for host in xal-id01:10.10.10.10 coa-sto01:10.10.20.10 cor-win01:10.10.30.10 hua-mon01:10.10.40.10; do'
                '  name="${host%%:*}"; ip="${host##*:}"'
                '  if ping -c 1 -W 2 "$ip" >/dev/null 2>&1; then'
                '    printf "  [OK]   %-10s (%s)\n" "$name" "$ip"'
                '  else'
                '    printf "  [FAIL] %-10s (%s)\n" "$name" "$ip"'
                '  fi'
                'done'
                'echo ""'
                'echo "=== 2. Ansible ping (Linux locales) ==="'
                '(cd ansible && ansible xal-id01,coa-sto01,hua-mon01 -m ping --vault-password-file ~/.nexo_vault_pass) || true'
                'echo ""'
                'echo "=== 3. Ansible win_ping (Windows Córdoba) ==="'
                '(cd ansible && ansible cor-win01 -m ansible.windows.win_ping --vault-password-file ~/.nexo_vault_pass) || true'
                'echo ""'
                'echo "=== 4. Ansible ping (Azure cld-app01) ==="'
                'CLOUD_IP=$(tofu -chdir=infra/cloud output -raw public_ip 2>/dev/null || true)'
                'if [ -n "$CLOUD_IP" ]; then'
                '  (cd ansible && ANSIBLE_HOST_KEY_CHECKING=False ansible cld-app01 -e "cloud_public_ip=$CLOUD_IP" -m ping --vault-password-file ~/.nexo_vault_pass) || true'
                'else'
                '  echo "  [INFO] Sin public_ip en OpenTofu (nube destruida o no aprovisionada)."'
                'fi'
            ) -join "`n")
            Invoke-Ctl -RemoteCommand $cmd -Description "Ejecutando ping ICMP y Ansible en toda la infraestructura..."
        }
    }

    "smb" {
        $cmd = (@(
            'echo "=== 1. Servidor Samba en coa-sto01 (10.10.20.10) ==="'
            '(cd ansible && ansible coa-sto01 -b -m shell -a ''echo "Servicio smbd: $(systemctl is-active smbd)"; echo "--- Recursos compartidos ---"; testparm -s 2>/dev/null | grep -E "^\[|path =|valid users"; echo "--- Sesiones activas ---"; smbstatus -b 2>/dev/null || true'' --vault-password-file ~/.nexo_vault_pass) || true'
            'echo ""'
            'echo "=== 2. Cliente Windows y unidad N: en cor-win01 (10.10.30.10) ==="'
            '(cd ansible && ansible cor-win01 -m ansible.windows.win_shell -a ''Get-SmbMapping | Format-Table -AutoSize; Get-ScheduledTask -TaskName NexoMountNAS -ErrorAction SilentlyContinue | Select-Object TaskName, State | Format-Table -AutoSize; Write-Output ("Unidad N:\ accesible: " + (Test-Path N:\))'' --vault-password-file ~/.nexo_vault_pass) || true'
        ) -join "`n")
        Invoke-Ctl -RemoteCommand $cmd -Description "Inspeccionando Samba en Coatepec y unidad N: en Córdoba..."
    }

    "storage" {
        $cmd = (@(
            'echo "=== 1. RAID 1 y NFS en coa-sto01 ==="'
            '(cd ansible && ansible coa-sto01 -b -m shell -a ''cat /proc/mdstat; echo "--- Uso de disco /srv/nas ---"; df -h /srv/nas; echo "--- Exportaciones NFS ---"; exportfs -v'' --vault-password-file ~/.nexo_vault_pass) || true'
            'echo ""'
            'echo "=== 2. Montaje NFSv4.2 en hua-mon01 ==="'
            '(cd ansible && ansible hua-mon01 -b -m shell -a ''mount | grep -E "nfs|/srv/nas|/mnt" || echo "Sin montaje NFS activo"'' --vault-password-file ~/.nexo_vault_pass) || true'
        ) -join "`n")
        Invoke-Ctl -RemoteCommand $cmd -Description "Verificando RAID 1, /srv/nas y montaje NFS..."
    }

    "iam" {
        $cmd = (@(
            'cd ansible && ansible xal-id01 -b -m shell -a ''for s in named slapd nginx docker; do printf "%-8s -> %s\n" "$s" "$(systemctl is-active $s 2>/dev/null || true)"; done; echo "--- Resolucion DNS (10.10.10.10) ---"; for h in sierraverde.test auth.sierraverde.test mail.sierraverde.test; do printf "%-24s -> %s\n" "$h" "$(dig @10.10.10.10 +short $h | tr "\n" " ")"; done; echo "--- Contenedores Keycloak ---"; docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"'' --vault-password-file ~/.nexo_vault_pass'
        ) -join "`n")
        Invoke-Ctl -RemoteCommand $cmd -Description "Verificando DNS (BIND9), OpenLDAP y Keycloak en Xalapa..."
    }

    "mail" {
        $cmd = (@(
            'cd ansible && ansible coa-sto01 -b -m shell -a ''for s in postfix dovecot opendkim; do printf "%-10s -> %s\n" "$s" "$(systemctl is-active $s 2>/dev/null || true)"; done; echo "--- Puertos de correo (25/143/8891) ---"; ss -tlnp | grep -E ":(25|143|8891)\b" || true; echo "--- Cola de correo ---"; mailq | tail -n 5'' --vault-password-file ~/.nexo_vault_pass'
        ) -join "`n")
        Invoke-Ctl -RemoteCommand $cmd -Description "Verificando Postfix, Dovecot y OpenDKIM en Coatepec..."
    }

    "vpn" {
        $cmd = (@(
            'cd ansible && ansible hua-mon01 -b -m shell -a ''wg show; echo "--- Ping por tunel hacia cld-app01 (10.10.99.2) ---"; ping -c 3 -W 2 10.10.99.2 || echo "Sin respuesta de 10.10.99.2 (verifica si cld-app01 esta encendida)"'' --vault-password-file ~/.nexo_vault_pass'
        ) -join "`n")
        Invoke-Ctl -RemoteCommand $cmd -Description "Verificando túnel WireGuard entre Huatusco y Azure..."
    }

    "zabbix" {
        $cmd = (@(
            'echo "=== 1. Contenedores Zabbix 7.2 en hua-mon01 ==="'
            '(cd ansible && ansible hua-mon01 -b -m shell -a ''docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"'' --vault-password-file ~/.nexo_vault_pass) || true'
            'echo ""'
            'echo "=== 2. Zabbix Agent 2 y política SCM en cor-win01 ==="'
            '(cd ansible && ansible cor-win01 -m ansible.windows.win_shell -a ''Get-Service "Zabbix Agent 2" | Format-Table -AutoSize; sc.exe qfailure "Zabbix Agent 2"'' --vault-password-file ~/.nexo_vault_pass) || true'
        ) -join "`n")
        Invoke-Ctl -RemoteCommand $cmd -Description "Verificando stack Zabbix 7.2 y agente en Windows..."
    }

    "portal" {
        $cmd = (@(
            'CLOUD_IP=$(tofu -chdir=infra/cloud output -raw public_ip 2>/dev/null || true)'
            'if [ -z "$CLOUD_IP" ]; then'
            '  echo "[AVISO] No hay IP publica en OpenTofu (nube destruida o no aprovisionada)."'
            '  exit 0'
            'fi'
            'echo "=== 1. Prueba HTTPS hacia https://$CLOUD_IP ==="'
            'curl -kIs --max-time 8 "https://$CLOUD_IP" | head -n 5 || echo "[WARN] Sin respuesta HTTPS en $CLOUD_IP"'
            'echo ""'
            'echo "=== 2. Contenedores en cld-app01 ==="'
            'cd ansible && ANSIBLE_HOST_KEY_CHECKING=False ansible cld-app01 -b -e "cloud_public_ip=$CLOUD_IP" -m shell -a ''docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"'' --vault-password-file ~/.nexo_vault_pass'
        ) -join "`n")
        Invoke-Ctl -RemoteCommand $cmd -Description "Verificando Portal Flask HTTPS y contenedores en Azure..."
    }

    "backup" {
        $cmd = (@(
            'echo "=== 1. Ejecutando respaldo manual de PostgreSQL desde hua-mon01 ==="'
            'cd ansible && ansible hua-mon01 -b -m command -a "/usr/local/bin/nexo-pg-backup.sh" --vault-password-file ~/.nexo_vault_pass'
            'echo ""'
            'echo "=== 2. Ultimos respaldos almacenados en coa-sto01 (/srv/nas) ==="'
            'ansible coa-sto01 -b -m shell -a ''find /srv/nas -maxdepth 3 -type f \( -name "*.sql*" -o -name "*.gz" -o -name "*.sha256" \) -printf "%TY-%Tm-%Td %TH:%TM  %8s B  %p\n" 2>/dev/null | sort | tail -n 10'' --vault-password-file ~/.nexo_vault_pass'
        ) -join "`n")
        Invoke-Ctl -RemoteCommand $cmd -Description "Ejecutando respaldo de trazabilidad y verificando archivos en NAS..."
    }

    "vault" {
        if ($VaultFile -and $VaultFile -notmatch '^[a-zA-Z0-9_./-]+$') {
            throw "Ruta de vault inválida: '$VaultFile'."
        }
        $maskFlag = if ($Mask) { "1" } else { "0" }
        $cmd = (@(
            "MASK=$maskFlag"
            "TARGET_FILE='$VaultFile'"
            'if [ -n "$TARGET_FILE" ]; then'
            '  if [ -f "$TARGET_FILE" ]; then'
            '    FILES="$TARGET_FILE"'
            '  elif [ -f "ansible/$TARGET_FILE" ]; then'
            '    FILES="ansible/$TARGET_FILE"'
            '  else'
            '    echo "[ERROR] No existe el archivo: $TARGET_FILE"'
            '    exit 1'
            '  fi'
            'else'
            '  FILES=$(grep -rl ''^[$]ANSIBLE_VAULT;'' ansible/ 2>/dev/null | sort || true)'
            'fi'
            'if [ -z "$FILES" ]; then'
            '  echo "[AVISO] No se encontraron archivos cifrados con Ansible Vault en ansible/."'
            '  exit 1'
            'fi'
            'while IFS= read -r f; do'
            '  [ -z "$f" ] && continue'
            '  echo "============================================================"'
            '  echo "Archivo: $f"'
            '  echo "Cabecera en disco: $(head -n 1 "$f")"'
            '  echo "------------------------------------------------------------"'
            '  if [ "$MASK" = "1" ]; then'
            '    ansible-vault view "$f" --vault-password-file ~/.nexo_vault_pass | sed -E ''s/^([[:space:]]*[a-zA-Z0-9_.-]+:[[:space:]]+).+/\1********/'''
            '  else'
            '    ansible-vault view "$f" --vault-password-file ~/.nexo_vault_pass'
            '  fi'
            '  echo ""'
            'done <<< "$FILES"'
        ) -join "`n")
        Invoke-Ctl -RemoteCommand $cmd -Description "Inspeccionando archivos cifrados con Ansible Vault..."
    }
}

$sw.Stop()
if ($Action -ne "help") {
    Write-Ok ("Acción '{0}' completada en {1:mm\:ss}." -f $Action, $sw.Elapsed)
}
