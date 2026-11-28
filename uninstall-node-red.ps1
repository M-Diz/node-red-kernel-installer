<#
.SYNOPSIS
    Desinstallation d'une (ou de plusieurs) instance(s) Node-RED.

.DESCRIPTION
    Livre dans le kernel (node-red-kernel\uninstall-node-red.ps1) : execute depuis
    son dossier, il desinstalle SON instance (service Node-Red-<instance> + dossier
    node-red-instanceX parent).

    Utilise depuis la racine du projet (hors kernel), il agit sur les instances
    installees sous -InstallRoot :
        -InstanceName instance2   une instance precise
        -All                      toutes les instances trouvees
        (sans parametre)          liste les instances et demande laquelle supprimer

    La creation/suppression de service Windows requiert des droits administrateur.

.PARAMETER KernelPath
    Dossier d'un kernel specifique a desinstaller (defaut : dossier du script,
    si celui-ci est bien un kernel deploye).

.PARAMETER InstallRoot
    Dossier racine ou chercher les instances en mode racine
    (defaut production : C:\ProgramData\Sonceboz Manufacturing).

.PARAMETER InstanceName
    Mode racine : nom de l'instance a desinstaller (ex. instance2).

.PARAMETER All
    Mode racine : desinstaller toutes les instances trouvees.

.EXAMPLE
    .\uninstall-node-red.ps1                          # depuis le kernel deploye
    .\uninstall-node-red.ps1 -InstanceName instance2  # depuis la racine du projet
    .\uninstall-node-red.ps1 -All -InstallRoot "..\Edge"
#>

#Requires -Version 5

[CmdletBinding()]
param(
    [string]$KernelPath   = "",
    [string]$InstallRoot  = "C:\ProgramData\Sonceboz Manufacturing",
    [string]$InstanceName = "",
    [switch]$All
)

$ErrorActionPreference = "Stop"

$KernelName = "node-red-kernel"

# ------------------------------- Fonctions -------------------------------

function Test-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Remove-NodeRedInstance([string]$Name, [string]$Folder) {
    # supprime le service (s'il existe) puis le dossier ; robocopy /MIR depuis un
    # dossier vide contourne la limite des chemins > 260 caracteres de Remove-Item
    $service = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if ($service) {
        if (-not (Test-Admin)) {
            throw "Droits administrateur requis pour supprimer le service $Name. " +
                  "Relancer dans une console elevee."
        }
        Write-Host "Arret du service $Name..."
        Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue
        $nssm = Join-Path $Folder "$KernelName\nssm.exe"
        if (Test-Path $nssm) {
            & $nssm remove $Name confirm | Out-Null
        } else {
            & sc.exe delete $Name | Out-Null
        }
        Write-Host "Service $Name supprime."
    }
    if (Test-Path $Folder) {
        Write-Host "Suppression du dossier $Folder..."
        $empty = Join-Path $env:TEMP ("empty-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
        New-Item -ItemType Directory -Path $empty | Out-Null
        & robocopy $empty $Folder /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -gt 7) { throw "Suppression robocopy echouee (code $LASTEXITCODE)" }
        Remove-Item $empty -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $Folder -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host "Dossier supprime."
    }
    Write-Host "Instance $Name desinstallee." -ForegroundColor Green
}

# --------------------- Determination du mode d'appel ---------------------

if (-not $KernelPath) {
    # script execute depuis un kernel deploye ? (node\node.exe a cote)
    if (Test-Path (Join-Path $PSScriptRoot "node\node.exe")) {
        $KernelPath = $PSScriptRoot
    }
}

if ($KernelPath) {

    # ------------------------- Mode kernel deploye -----------------------

    $KernelDir  = $KernelPath
    if (-not (Test-Path (Join-Path $KernelDir "node\node.exe"))) {
        throw "Pas un kernel Node-RED : $KernelDir (node\node.exe introuvable)"
    }
    $DestFolder = Split-Path $KernelDir -Parent
    $InstanceFolder = Split-Path $DestFolder -Leaf
    if ($InstanceFolder -notlike "node-red-instance*") {
        throw "Le parent du kernel n'est pas une instance : $DestFolder (attendu node-red-instanceX)"
    }
    $ServiceName = "Node-Red-" + $InstanceFolder.Substring("node-red-".Length)
    Write-Host "Desinstallation de l'instance $InstanceFolder..."
    Remove-NodeRedInstance -Name $ServiceName -Folder $DestFolder
}
else {

    # ------------------- Mode racine (projet / exploitation) -------------

    $instances = Get-ChildItem $InstallRoot -Directory -Filter "node-red-instance*" -ErrorAction SilentlyContinue |
        Sort-Object Name
    if (-not $instances) {
        Write-Host "Aucune instance trouvee sous $InstallRoot"
        exit 0
    }

    if ($InstanceName) {
        $targets = $instances | Where-Object { $_.Name -eq "node-red-$InstanceName" }
        if (-not $targets) {
            throw "Instance 'node-red-$InstanceName' introuvable sous $InstallRoot"
        }
    }
    elseif ($All) {
        $targets = $instances
    }
    else {
        Write-Host "Instances trouvees sous $InstallRoot :"
        for ($i = 0; $i -lt $instances.Count; $i++) {
            $svc = Get-Service -Name ("Node-Red-" + $instances[$i].Name.Substring("node-red-".Length)) `
                -ErrorAction SilentlyContinue
            $state = if ($svc) { "service $($svc.Status)" } else { "sans service" }
            Write-Host ("  [{0}] {1}  ({2})" -f ($i + 1), $instances[$i].Name, $state)
        }
        $pick = Read-Host "Numero a desinstaller (vide pour annuler)"
        if ($pick -notmatch '^\d+$' -or [int]$pick -lt 1 -or [int]$pick -gt $instances.Count) {
            Write-Host "Annule."
            exit 0
        }
        $targets = @($instances[[int]$pick - 1])
    }

    foreach ($t in $targets) {
        $suffix = $t.Name.Substring("node-red-".Length)
        Remove-NodeRedInstance -Name "Node-Red-$suffix" -Folder $t.FullName
    }
}
