<#
.SYNOPSIS
    Punto de entrada único para orquestar NEXO como Código desde Windows.
.DESCRIPTION
    Ejecuta Vagrant localmente en infra/local y delega OpenTofu, Ansible,
    pruebas de humo, lint y control de Azure al nodo de control (ctl-nexo01) vía SSH.
.EXAMPLE
    .\nexo.ps1 up
    .\nexo.ps1 rebuild -Node coa-sto01
    .\nexo.ps1 sync -Limit cor-win01
    .\nexo.ps1 pause-cloud
#>

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ValidateSet(
        "help", "up", "provision-local", "provision-cloud", "sync",
        "rebuild", "test", "lint", "status", "pause-cloud",
        "start-cloud", "destroy-cloud", "destroy"
    )]
    [string]$Action = "help",

    [ValidateSet("", "xal-id01", "coa-sto01", "cor-win01", "hua-mon01")]
    [string]$Node = "",

    [string]$Limit = "",

    [string]$CtlSsh = "ctl-nexo01",

    [string]$RemoteRepo = "~/nexo-como-codigo"
)

$ErrorActionPreference = "Stop"
$LocalInfraDir = Join-Path $PSScriptRoot "infra\local"

function Write-Step {
    param([string]$Message)
    Write-Host "`n>>> $Message" -ForegroundColor Cyan
}

function Invoke-Vagrant {
    param([string[]]$VagrantArgs)
    if (-not (Test-Path $LocalInfraDir)) {
        throw "No se encontró el directorio local de Vagrant: $LocalInfraDir"
    }
    Push-Location $LocalInfraDir
    try {
        & vagrant @VagrantArgs
        if ($LASTEXITCODE -ne 0) {
            throw "Vagrant falló con código de salida $LASTEXITCODE (args: $($VagrantArgs -join ' '))"
        }
    }
    finally {
        Pop-Location
    }
}

function Invoke-Ctl {
    param([string]$RemoteCommand)
    $fullCmd = "cd $RemoteRepo && $RemoteCommand"
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($fullCmd))
    & ssh $CtlSsh "bash -l -c 'source <(printf %s $b64 | base64 -d)'"
    if ($LASTEXITCODE -ne 0) {
        throw "El comando remoto en '$CtlSsh' falló con código $LASTEXITCODE."
    }
}

function Show-Help {
    @"
NEXO como Código — Orquestador único (Windows -> Vagrant + ctl-nexo01)

Uso:
  .\nexo.ps1 <accion> [-Node <vm>] [-Limit <grupo_o_host>] [-CtlSsh <alias_o_user@ip>]

Acciones principales:
  up                Flujo completo: vagrant up + make deploy-all (Azure + sync-config) + make test
  provision-local   Levanta las 4 VMs locales (o una sola con -Node <vm>)
  provision-cloud   Aprovisiona Azure con OpenTofu (make provision-cloud en ctl-nexo01)
  sync              Ejecuta make sync-config en ctl-nexo01 (soporta -Limit <host>)
  rebuild           Simulacro DR: destruye y recrea -Node <vm> en local y corre make sync-config
  test              Corre pruebas de humo de Xalapa y Coatepec (make test)
  lint              Valida sintaxis Ansible y gitleaks (make lint)
  status            Muestra estado de Vagrant local y estado/IP de cld-app01 en Azure

Control de costos en Azure:
  pause-cloud       Desasigna cld-app01 (az vm deallocate) conservando IP y datos
  start-cloud       Enciende cld-app01 (az vm start)
  destroy-cloud     Destruye todos los recursos de rg-nexo (tofu destroy -auto-approve)
  destroy           Destruye nube (tofu destroy) y las 4 VMs locales (vagrant destroy -f)

Ejemplos:
  .\nexo.ps1 up
  .\nexo.ps1 rebuild -Node xal-id01
  .\nexo.ps1 sync -Limit hua-mon01
  .\nexo.ps1 status -CtlSsh administrador@10.10.10.5
"@ | Write-Host
}

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

switch ($Action) {
    "help" {
        Show-Help
    }

    "up" {
        Write-Step "[1/3] Aprovisionando laboratorio local (Vagrant)..."
        Invoke-Vagrant @("up")

        Write-Step "[2/3] Aprovisionando Azure y sincronizando configuración (make deploy-all)..."
        Invoke-Ctl "make deploy-all"

        Write-Step "[3/3] Ejecutando pruebas de humo (make test)..."
        Invoke-Ctl "make test"
    }

    "provision-local" {
        if ($Node) {
            Write-Step "Levantando VM local '$Node'..."
            Invoke-Vagrant @("up", $Node)
        }
        else {
            Write-Step "Levantando las 4 VMs locales..."
            Invoke-Vagrant @("up")
        }
    }

    "provision-cloud" {
        Write-Step "Aprovisionando nube pública en Azure (OpenTofu)..."
        Invoke-Ctl "make provision-cloud"
    }

    "sync" {
        $limitArg = if ($Limit) { " LIMIT=$Limit" } else { "" }
        Write-Step "Sincronizando configuración con Ansible (make sync-config$limitArg)..."
        Invoke-Ctl "make sync-config$limitArg"
    }

    "rebuild" {
        if (-not $Node) {
            throw "La acción 'rebuild' requiere especificar -Node (xal-id01, coa-sto01, cor-win01 o hua-mon01)."
        }
        $limitArg = if ($Limit) { " LIMIT=$Limit" } else { "" }

        Write-Step "[1/2] Destruyendo y recreando '$Node' en VirtualBox..."
        Invoke-Vagrant @("destroy", "-f", $Node)
        Invoke-Vagrant @("up", $Node)

        Write-Step "[2/2] Reconfigurando entorno con purga ARP/SSH automática (make sync-config$limitArg)..."
        Invoke-Ctl "make sync-config$limitArg"
    }

    "test" {
        Write-Step "Ejecutando pruebas de humo..."
        Invoke-Ctl "make test"
    }

    "lint" {
        Write-Step "Ejecutando validación de sintaxis y detección de secretos..."
        Invoke-Ctl "make lint"
    }

    "status" {
        Write-Step "Estado de VMs locales (Vagrant):"
        Invoke-Vagrant @("status")

        Write-Step "Estado de Azure (rg-nexo / cld-app01):"
        Invoke-Ctl 'az vm show -g rg-nexo -n cld-app01 -d --query "{estado:powerState, ip:publicIps}" -o table 2>/dev/null || echo "rg-nexo no existe o cld-app01 destruida"'
    }

    "pause-cloud" {
        Write-Step "Desasignando VM cld-app01 en Azure..."
        Invoke-Ctl "az vm deallocate -g rg-nexo -n cld-app01"
    }

    "start-cloud" {
        Write-Step "Encendiendo VM cld-app01 en Azure..."
        Invoke-Ctl "az vm start -g rg-nexo -n cld-app01"
    }

    "destroy-cloud" {
        Write-Step "Destruyendo recursos de Azure (OpenTofu)..."
        Invoke-Ctl "cd infra/cloud && tofu destroy -auto-approve"
    }

    "destroy" {
        Write-Step "[1/2] Destruyendo recursos de Azure..."
        Invoke-Ctl "cd infra/cloud && tofu destroy -auto-approve"

        Write-Step "[2/2] Destruyendo las 4 VMs locales..."
        Invoke-Vagrant @("destroy", "-f")
    }
}

$stopwatch.Stop()
if ($Action -ne "help") {
    Write-Host "`n[OK] Acción '$Action' completada en $($stopwatch.Elapsed.ToString('mm\:ss'))." -ForegroundColor Green
}
