<#
.SYNOPSIS
    Lancement manuel d'une instance Node-RED sur un PC edge (en console, avant-plan).

.DESCRIPTION
    Demarre Node-RED avec exactement la meme ligne de commande que le service NSSM :
        node.exe red.js -u <kernel>\data -D <surcharges de settings-overrides.txt>
    Arret : Ctrl+C dans la console.

    Attention : si le service Node-Red-<instance> est deja demarre, les deux
    processus se disputeront le meme port. Arreter le service avant, ou utiliser
    une autre instance.

.PARAMETER InstallRoot
    Dossier racine d'installation (defaut production : C:\ProgramData\Sonceboz Manufacturing).
    En test, pointer vers le dossier Edge du projet.

.PARAMETER InstanceName
    Nom de l'instance (defaut : instance1).

.EXAMPLE
    .\start-node-red.ps1
    .\start-node-red.ps1 -InstanceName instance2
    .\start-node-red.ps1 -InstallRoot "..\Edge"
#>

#Requires -Version 5

[CmdletBinding()]
param(
    [string]$InstallRoot  = "C:\ProgramData\Sonceboz Manufacturing",
    [string]$InstanceName = "instance1"
)

$ErrorActionPreference = "Stop"

$KernelName = "node-red-kernel"
$DestFolder = Join-Path $InstallRoot "node-red-$InstanceName"
$KernelDir  = Join-Path $DestFolder $KernelName
$NodeExe    = Join-Path $KernelDir "node\node.exe"
$NodeRedJs  = Join-Path $KernelDir "node_modules\node-red\red.js"
$DataDir    = Join-Path $KernelDir "data"

foreach ($file in @($NodeExe, $NodeRedJs)) {
    if (-not (Test-Path $file)) { throw "Fichier introuvable : $file (instance $InstanceName non installee ?)" }
}

# meme construction que le service : settings-overrides.txt -> options -D
$NodeArgs = @($NodeRedJs, "-u", $DataDir)
$OverridesFile = Join-Path $DataDir "settings-overrides.txt"
if (Test-Path $OverridesFile) {
    Get-Content $OverridesFile | ForEach-Object {
        $line = $_.Trim()
        if ($line -ne "" -and -not $line.StartsWith("#")) {
            $NodeArgs += @("-D", $line)
        }
    }
}

# avertir si le service de cette instance tourne deja (conflit de port imminent)
$ServiceName = "Node-Red-$InstanceName"
$service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
if ($service -and $service.Status -eq "Running") {
    Write-Warning "Le service $ServiceName est deja demarre : il ecoute deja le port de cette instance."
    Write-Warning "Arretez-le (Stop-Service $ServiceName) ou utilisez une autre instance."
}

# dossier de travail (-u) : node-red-kernel\data\, en chemin absolu
Write-Host "Demarrage de Node-RED ($InstanceName) :"
Write-Host "  & node.exe red.js -u $DataDir"
Write-Host "Arret : Ctrl+C"
Write-Host ""

& $NodeExe @NodeArgs
