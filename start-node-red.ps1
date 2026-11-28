<#
.SYNOPSIS
    Lancement manuel de l'instance Node-RED de ce kernel (console, avant-plan).

.DESCRIPTION
    Ce script est livre dans le kernel (node-red-kernel\start-node-red.ps1) :
    execute depuis le dossier du kernel deploye sur le PC edge, il retrouve
    automatiquement l'instance (dossier parent, ex. node-red-instance1) et son
    service. Il utilise la meme ligne de commande que le service NSSM :
        node.exe red.js -u <kernel>\data -D <surcharges de settings-overrides.txt>
    Arret : Ctrl+C dans la console.

    Attention : si le service Node-Red-<instance> est deja demarre, les deux
    processus se disputeront le meme port. Arreter le service avant.

.PARAMETER KernelPath
    Dossier du kernel a demarrer (defaut : le dossier contenant ce script).

.EXAMPLE
    .\start-node-red.ps1
    .\start-node-red.ps1 -KernelPath "C:\ProgramData\Sonceboz Manufacturing\node-red-instance1\node-red-kernel"
#>

#Requires -Version 5

[CmdletBinding()]
param(
    # NB : $PSScriptRoot n'est pas utilisable comme valeur par defaut de parametre
    # sous Windows PowerShell 5.1 (chaine vide) : resolu dans le corps du script.
    [string]$KernelPath = ""
)

$ErrorActionPreference = "Stop"

if (-not $KernelPath) { $KernelPath = $PSScriptRoot }
$KernelDir  = $KernelPath
$NodeExe    = Join-Path $KernelDir "node\node.exe"
$NodeRedJs  = Join-Path $KernelDir "node_modules\node-red\red.js"
$DataDir    = Join-Path $KernelDir "data"

foreach ($file in @($NodeExe, $NodeRedJs)) {
    if (-not (Test-Path $file)) { throw "Fichier introuvable : $file (kernel incomplet dans $KernelDir ?)" }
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

# avertir si le service de cette instance tourne deja (conflit de port imminent) ;
# l'instance est le dossier parent du kernel, ex. node-red-instance1
$DestFolder = Split-Path $KernelDir -Parent
$InstanceFolder = Split-Path $DestFolder -Leaf
if ($InstanceFolder -like "node-red-instance*") {
    $ServiceName = "Node-Red-" + $InstanceFolder.Substring("node-red-".Length)
    $service = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if ($service -and $service.Status -eq "Running") {
        Write-Warning "Le service $ServiceName est deja demarre : il ecoute deja le port de cette instance."
        Write-Warning "Arretez-le (Stop-Service $ServiceName) ou utilisez une autre instance."
    }
}

# dossier de travail (-u) : node-red-kernel\data\, en chemin absolu
Write-Host "Demarrage de Node-RED ($InstanceFolder) :"
Write-Host "  & node.exe red.js -u $DataDir"
Write-Host "Arret : Ctrl+C"
Write-Host ""

& $NodeExe @NodeArgs
