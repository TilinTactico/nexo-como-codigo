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
        "destroy"
    )]
    [string]$Action = "help",

    [string]$Node = "",

    [object]$Limit = "",

    [switch]$Suspend,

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
    $fullCmd = "cd $RepoPath && $RemoteCommand"
    Write-Host "[$CtlSsh] $RemoteCommand" -ForegroundColor DarkGray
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
  .\nexo.ps1 <accion> [-Node <vm>] [-Limit <filtro>] [-Suspend]

Acciones disponibles:
  help              Muestra esta ayuda
  status            Muestra el estado de VMs locales (Vagrant) y Azure (cld-app01)
  lint              Ejecuta validación de sintaxis Ansible y pre-commit/gitleaks
  up                Levanta local (vagrant up), despliega nube/configuración (make deploy-all) y corre pruebas (make test)
  provision-local   Ejecuta 'vagrant up' en el laboratorio local
  provision-cloud   Ejecuta 'make provision-cloud' en ctl-nexo01
  configure         Ejecuta 'make configure' en ctl-nexo01
  sync              Ejecuta 'make sync-config' (acepta -Limit <host/grupo>)
  test              Ejecuta 'make test' en ctl-nexo01
  rebuild           Destruye, levanta y resincroniza un nodo local (-Node <vm>)
  pause-local       Apaga (vagrant halt) o suspende (-Suspend) las VMs locales sin destruirlas
  pause-cloud       Desasigna cld-app01 (az vm deallocate) conservando IP y datos
  start-cloud       Inicia cld-app01 (az vm start) y resincroniza nube/monitoreo
  destroy-cloud     Destruye los recursos de Azure vía OpenTofu
  destroy           Destruye recursos en Azure y VMs locales (vagrant destroy -f)

Ejemplos:
  .\nexo.ps1 status
  .\nexo.ps1 sync -Limit cloud,huatusco
  .\nexo.ps1 rebuild -Node coa-sto01
  .\nexo.ps1 pause-local
  .\nexo.ps1 pause-local -Suspend
  .\nexo.ps1 destroy-cloud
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
}

$sw.Stop()
if ($Action -ne "help") {
    Write-Ok ("Acción '{0}' completada en {1:mm\:ss}." -f $Action, $sw.Elapsed)
}