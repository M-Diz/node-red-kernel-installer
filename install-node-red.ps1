<#
.SYNOPSIS
    Installation de Node-RED sur un PC edge (offline, depuis le partage serveur).

.DESCRIPTION
    Copie node-red-kernel.zip, son empreinte SHA-256 et le dossier 7zip depuis le
    partage serveur, verifie l'integrite du ZIP, extrait dans
    C:\ProgramData\Sonceboz Manufacturing\node-red-instance1 (par defaut) et
    installe un service Windows via NSSM.

    Multi-instances : le dossier de travail (-u) etant dedie, plusieurs instances
    peuvent coexister sur le meme PC. Chaque instance a :
        - son dossier :  node-red-<instance>
        - son service :  Node-Red-<instance>
        - son port    :  uiPort dans node-red-kernel\data\settings-overrides.txt

    Lance sans commutateur d'action, le script affiche un menu :
        [I] Installer une nouvelle instance (service Windows, admin requis)
        [F] Test local : fichiers seuls, depuis .\Serveur vers .\Edge
            (sans service, sans droits admin)
        [D] Desinstaller une ou des instances existantes
        [Q] Quitter

    Les commutateurs (-Uninstall, -SkipService, -UninstallExisting) court-circuitent
    le menu : usage scripte (GPO, SCCM).

    Si l'instance cible existe deja, le script propose (interactivement) :
        [R] desinstaller puis reinstaller la meme instance
        [N] installer dans la prochaine instance libre (instance2, instance3, ...)
        [Q] quitter sans rien modifier (comportement par defaut en mode silencieux)

.PARAMETER ShareFolder
    Dossier partage serveur contenant node-red-kernel.zip, son .sha256 et 7zip\.

.PARAMETER InstanceName
    Nom de l'instance (defaut : instance1).

.PARAMETER UninstallExisting
    Mode silencieux (GPO) : desinstalle l'instance existante puis reinstalle la
    meme, sans question. Sans ce commutateur, une instance existante est ignoree.

.PARAMETER InstallRoot
    Dossier racine d'installation (defaut : C:\ProgramData\Sonceboz Manufacturing,
    valeur de production). Pour un test, pointer vers un dossier dedie, ex. le
    dossier Edge du projet : les instances sont creees en dessous (node-red-instance1...).

.PARAMETER Uninstall
    Mode desinstallation : ne rien installer, supprimer des instances.
    Avec -InstanceName : desinstalle cette instance. Avec -All : toutes.
    Sans les deux : liste les instances et demande laquelle supprimer.

.PARAMETER All
    Avec -Uninstall : desinstaller toutes les instances trouvees sous -InstallRoot.

.EXAMPLE
    .\install-node-red.ps1                                          # menu interactif
    .\install-node-red.ps1 -InstanceName instance2
    .\install-node-red.ps1 -UninstallExisting
    .\install-node-red.ps1 -SkipService
    .\install-node-red.ps1 -Uninstall -InstanceName instance2
    .\install-node-red.ps1 -Uninstall -All
    .\install-node-red.ps1 -ShareFolder "..\Serveur" -InstallRoot "..\Edge"   # test local
#>

#Requires -Version 5

[CmdletBinding()]
param(
    [string]$ShareFolder   = "\\serveur\partage\node-red",
    [string]$InstanceName  = "instance1",
    [string]$InstallRoot   = "C:\ProgramData\Sonceboz Manufacturing",
    [switch]$UninstallExisting,
    [switch]$SkipService,
    [switch]$Uninstall,
    [switch]$All
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

# ----------------------------- Configuration -----------------------------

$KernelName = "node-red-kernel"

# ------------------------------- Fonctions -------------------------------

function Write-Step([string]$Message) {
    Write-Host ""
    Write-Host "=== $Message ===" -ForegroundColor Cyan
}

function Test-InstanceFree([string]$Name) {
    return (-not (Test-Path (Join-Path $DestRoot "node-red-$Name"))) -and
           (-not (Get-Service -Name "Node-Red-$Name" -ErrorAction SilentlyContinue))
}

function Find-FreeInstanceName {
    for ($i = 2; $i -le 50; $i++) {
        $candidate = "instance$i"
        if (Test-InstanceFree $candidate) { return $candidate }
    }
    throw "Aucun numero d'instance libre trouve (instance2..instance50 tous occupes). Supprimez une instance existante ou specifiez un nom libre via -InstanceName."
}

function Remove-NodeRedInstance([string]$Name, [string]$Folder) {
    $service = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if ($service) {
        Write-Host "Arret du service $Name..."
        Stop-Service -Name $Name -Force -ErrorAction SilentlyContinue
        # NSSM de l'instance (avant suppression du dossier), sinon sc.exe en repli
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
        # node_modules contient des chemins > 260 caracteres que Remove-Item (PS5)
        # n'arrive pas a supprimer : robocopy /MIR depuis un dossier vide n'a pas
        # cette limite. Codes 0-7 = succes pour robocopy.
        $empty = Join-Path $env:TEMP ("empty-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
        New-Item -ItemType Directory -Path $empty | Out-Null
        & robocopy $empty $Folder /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -gt 7) { throw "Suppression du dossier $Folder echouee (robocopy code $LASTEXITCODE). Fermez les processus qui utilisent ce dossier puis relancez." }
        Remove-Item $empty -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item $Folder -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-UiPort([string]$OverridesPath) {
    # uiPort declare dans settings-overrides.txt (une ligne cle=valeur), 1880 par defaut
    if (Test-Path $OverridesPath) {
        foreach ($line in Get-Content $OverridesPath) {
            if ($line -match '^\s*uiPort\s*=\s*(\d+)\s*$') { return $Matches[1] }
        }
    }
    return "1880"
}

function Test-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-FreeSpace([string]$Path, [long]$RequiredBytes, [string]$Usage) {
    # verifie l'espace libre sur le disque qui heberge $Path (saute pour un UNC)
    $root = [System.IO.Path]::GetPathRoot([System.IO.Path]::GetFullPath($Path))
    if ($root -like '\\*') {
        Write-Warning "Espace disque non verifiable sur le partage $root ($Usage)."
        return
    }
    $drive = Get-PSDrive -Name $root.TrimEnd('\').TrimEnd(':') -ErrorAction SilentlyContinue
    if (-not $drive) { return }
    if ($drive.Free -lt $RequiredBytes) {
        throw ("Espace disque insuffisant sur {0} : {1:N1} Go libres, {2:N1} Go requis pour {3}. " +
               "Liberez de l'espace puis relancez l'installation.") -f `
            $root, ($drive.Free / 1GB), ($RequiredBytes / 1GB), $Usage
    }
}

function Get-InstanceFolders([string]$Root) {
    return Get-ChildItem $Root -Directory -Filter "node-red-instance*" -ErrorAction SilentlyContinue |
        Sort-Object Name
}

function Show-InstanceList([object[]]$Instances) {
    for ($i = 0; $i -lt $Instances.Count; $i++) {
        $suffix = $Instances[$i].Name.Substring("node-red-".Length)
        $svc = Get-Service -Name "Node-Red-$suffix" -ErrorAction SilentlyContinue
        $state = if ($svc) { "service $($svc.Status)" } else { "sans service" }
        Write-Host ("  [{0}] {1}  ({2})" -f ($i + 1), $Instances[$i].Name, $state)
    }
}

function Remove-Instances([object[]]$Folders) {
    # des droits admin ne sont requis que si un service est present
    foreach ($f in $Folders) {
        $suffix = $f.Name.Substring("node-red-".Length)
        if ((Get-Service -Name "Node-Red-$suffix" -ErrorAction SilentlyContinue) -and -not (Test-Admin)) {
            throw "Droits administrateur requis pour supprimer le service de $($f.Name). " +
                  "Relancer dans une console elevee."
        }
    }
    foreach ($f in $Folders) {
        $suffix = $f.Name.Substring("node-red-".Length)
        Remove-NodeRedInstance -Name "Node-Red-$suffix" -Folder $f.FullName
    }
}

function Remove-InstancesOnDemand([string]$Root) {
    # liste les instances sous $Root et demande laquelle (ou lesquelles) supprimer
    $instances = @(Get-InstanceFolders $Root)
    if ($instances.Count -eq 0) {
        Write-Host "Aucune instance trouvee sous $Root"
        Write-Host "Pour un edge de test : .\install-node-red.ps1 -Uninstall -InstallRoot .\Edge"
        exit 0
    }
    Write-Host "Instances trouvees sous ${Root} :"
    Show-InstanceList $instances
    Write-Host "  [A] Toutes"
    $pick = Read-Host "Numero a desinstaller (vide pour annuler)"
    if ($pick -match '^[Aa]$') {
        Remove-Instances $instances
    }
    elseif ($pick -match '^\d+$' -and [int]$pick -ge 1 -and [int]$pick -le $instances.Count) {
        Remove-Instances @($instances[[int]$pick - 1])
    }
    else {
        Write-Host "Annule."
        exit 0
    }
    exit 0
}

# ------------------------- Choix de l'action (menu) -----------------------

# menu interactif uniquement si aucun commutateur d'action n'est passe ;
# -Uninstall, -SkipService ou -UninstallExisting = usage scripte (GPO), sans menu
if (-not ($Uninstall -or $SkipService -or $UninstallExisting)) {
    Write-Host ""
    Write-Host "=== Installation / desinstallation Node-RED (PC edge) ===" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  [I] Installer une nouvelle instance (service Windows, admin requis)"
    Write-Host "  [F] Test local : fichiers seuls, depuis .\Serveur vers .\Edge (sans service, sans admin)"
    Write-Host "  [D] Desinstaller une ou des instances existantes"
    Write-Host "  [Q] Quitter"
    $answer = Read-Host "Choix (vide = Q)"
    switch -Wildcard ($answer) {
        'I*' { }                                # mode normal par defaut
        'F*' {
            # mode test local du projet : equivalence de
            #   -SkipService -ShareFolder .\Serveur -InstallRoot .\Edge
            $SkipService = $true
            $ShareFolder = Join-Path $PSScriptRoot "Serveur"
            $InstallRoot = Join-Path $PSScriptRoot "Edge"
        }
        'D*' { $Uninstall = $true }
        default { Write-Host "Annule : aucune modification."; exit 0 }
    }
}

# -------------------- Mode desinstallation sur demande -------------------

# affecte APRES le menu : le choix [F] peut avoir redefini $InstallRoot
$DestRoot = $InstallRoot

if ($Uninstall) {
    Write-Step "Desinstallation d'instance(s) sous $DestRoot"
    if ($All) {
        $targets = @(Get-InstanceFolders $DestRoot)
        if ($targets.Count -eq 0) {
            Write-Host "Aucune instance trouvee sous $DestRoot"
            Write-Host "Pour un edge de test : .\install-node-red.ps1 -Uninstall -InstallRoot .\Edge [-All]"
            exit 0
        }
        Remove-Instances $targets
    }
    elseif ($PSBoundParameters.ContainsKey('InstanceName')) {
        $folder = Join-Path $DestRoot "node-red-$InstanceName"
        if (-not (Test-Path $folder)) { throw "Desinstallation impossible : instance 'node-red-$InstanceName' introuvable sous $DestRoot." }
        Remove-Instances @([pscustomobject]@{ Name = "node-red-$InstanceName"; FullName = $folder })
    }
    else {
        Remove-InstancesOnDemand $DestRoot
    }
    exit 0
}

# ----------------------------- Pre-requis --------------------------------

Write-Step "Pre-requis"

# la creation d'un service Windows exige des droits administrateur : on echoue
# avant la copie/extraction plutot qu'apres plusieurs minutes de travail inutile
# (verification sautee en mode -SkipService, qui n'installe pas de service)
if (-not $SkipService) {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw "Droits administrateur requis pour installer le service. " +
              "Relancer dans une console elevee (clic droit -> Executer en tant qu'administrateur), " +
              "ou via GPO/SCCM (contexte SYSTEM, deja eleve). " +
              "(Ou utiliser -SkipService pour installer uniquement les fichiers.)"
    }
}

# --- acces au partage serveur ---
# on distingue trois cas pour un diagnostic clair :
#   1. serveur SMB injoignable (test TCP 445, timeout 3 s, evite un Test-Path UNC bloquant)
#   2. partage/dossier inaccessible
#   3. fichiers du kernel manquants
$ZipSharePath = Join-Path $ShareFolder "node-red-kernel.zip"

if ($ShareFolder -like '\\*') {
    $server = ($ShareFolder -split '\\') | Where-Object { $_ } | Select-Object -First 1
    $tcp = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $tcp.BeginConnect($server, 445, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne(3000) -or -not $tcp.Connected) {
            throw "timeout"
        }
    } catch {
        throw "Serveur SMB '$server' injoignable (port 445, timeout 3 s). Verifiez le reseau et l'etat du serveur, puis relancez l'installation."
    } finally {
        $tcp.Close()
    }
}

if (-not (Test-Path -LiteralPath $ShareFolder -PathType Container)) {
    if ($ShareFolder -like '\\*') {
        throw "Partage serveur inaccessible ou inexistant : $ShareFolder. Le serveur repond mais le dossier est introuvable : verifiez le nom du partage puis relancez."
    }
    throw "Dossier de partage introuvable : $ShareFolder. Verifiez le parametre -ShareFolder puis relancez."
}

foreach ($file in @(
    $ZipSharePath,
    (Join-Path $ShareFolder "node-red-kernel.zip.sha256"),
    (Join-Path $ShareFolder "7zip\7z.exe"))) {
    if (-not (Test-Path -LiteralPath $file)) {
        throw "Fichier introuvable sur le partage : $file. Le partage est accessible mais le kernel est incomplet : relancez le build serveur (build-node-red-kernel.ps1)."
    }
}

# --- espace disque requis ---
# mesure sur un kernel construit : ~5x la taille du ZIP (626 Mo extraits pour 144 Mo compresses)
$zipSize = (Get-Item -LiteralPath $ZipSharePath).Length
Test-FreeSpace -Path $env:TEMP -RequiredBytes ([long]($zipSize * 1.5)) -Usage "la copie temporaire du ZIP"
Test-FreeSpace -Path $DestRoot  -RequiredBytes ([long]($zipSize * 5))   -Usage "l'extraction de l'instance $InstanceName"

# ----------------------- Instance deja presente ? ------------------------

$DestFolder  = Join-Path $DestRoot "node-red-$InstanceName"
$ServiceName = "Node-Red-$InstanceName"

Write-Step "Instance cible : $InstanceName"

if ((Test-Path $DestFolder) -or (Get-Service -Name $ServiceName -ErrorAction SilentlyContinue)) {

    if ($UninstallExisting) {
        # mode silencieux (GPO) : desinstaller puis reinstaller la meme instance
        Write-Host "Instance existante + -UninstallExisting : desinstallation puis reinstallation."
        Remove-NodeRedInstance -Name $ServiceName -Folder $DestFolder
    }
    else {
        Write-Host "L'instance $InstanceName existe deja sur ce PC."
        Write-Host ""
        Write-Host "  [R] Desinstaller puis reinstaller $InstanceName"
        Write-Host "  [N] Installer dans la prochaine instance libre (instance2, ...)"
        Write-Host "  [D] Desinstaller une instance existante (au choix)"
        Write-Host "  [Q] Quitter sans rien modifier (defaut)"
        $answer = Read-Host "Choix"
        switch -Wildcard ($answer) {
            'R*' {
                Remove-NodeRedInstance -Name $ServiceName -Folder $DestFolder
            }
            'N*' {
                $InstanceName = Find-FreeInstanceName
                $DestFolder  = Join-Path $DestRoot "node-red-$InstanceName"
                $ServiceName = "Node-Red-$InstanceName"
                Write-Host "Nouvelle instance choisie : $InstanceName"
            }
            'D*' {
                Remove-InstancesOnDemand $DestRoot
            }
            default {
                Write-Host "Installation annulee : $InstanceName laisse en l'etat."
                exit 0
            }
        }
    }
}

# ------------------- Copie + verification depuis le partage --------------

Write-Step "Copie depuis $ShareFolder"

$StagingDir = Join-Path $env:TEMP ("node-red-install-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $StagingDir | Out-Null

try {
    $ZipPath   = Join-Path $StagingDir "node-red-kernel.zip"
    $HashPath  = "$ZipPath.sha256"
    $SevenZipDir = Join-Path $StagingDir "7zip"

    Copy-Item (Join-Path $ShareFolder "node-red-kernel.zip") $ZipPath -Force
    Copy-Item (Join-Path $ShareFolder "node-red-kernel.zip.sha256") $HashPath -Force
    Copy-Item (Join-Path $ShareFolder "7zip") $SevenZipDir -Recurse -Force

    # ---------------------- Verification du checksum ---------------------

    Write-Step "Verification du checksum SHA-256"

    $expected = (Get-Content $HashPath).Trim().Split(' ')[0]
    $actual   = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash
    if ($actual -ne $expected) {
        throw "Checksum SHA-256 invalide : le ZIP copie est corrompu (attendu $expected, obtenu $actual). Verifiez le reseau puis relancez l'installation."
    }
    Write-Host "Checksum SHA-256 OK"

    # ----------------------------- Extraction ----------------------------

    Write-Step "Extraction vers $DestFolder"

    if (-not (Test-Path $DestFolder)) { New-Item -ItemType Directory -Path $DestFolder | Out-Null }

    $SevenZipExe = Join-Path $SevenZipDir "7z.exe"
    if (Test-Path $SevenZipExe) {
        & $SevenZipExe x $ZipPath "-o$DestFolder" -y -bso0
        if ($LASTEXITCODE -ne 0) { throw "Extraction 7-Zip echouee (code $LASTEXITCODE). Verifiez l'espace disque disponible puis relancez l'installation." }
    } else {
        Write-Host "7-Zip absent, repli sur Expand-Archive..."
        Expand-Archive -Path $ZipPath -DestinationPath $DestFolder -Force
    }

    $KernelDir = Join-Path $DestFolder $KernelName
    $DataDir   = Join-Path $KernelDir "data"
    $NssmExe   = Join-Path $KernelDir "nssm.exe"
    if (-not (Test-Path $NssmExe))  { throw "Post-extraction incomplete : nssm.exe introuvable ($NssmExe). Le kernel sur le partage est peut-etre incomplet : relancez le build serveur." }
    if (-not (Test-Path $DataDir))  { throw "Post-extraction incomplete : dossier data introuvable ($DataDir). Le kernel sur le partage est peut-etre incomplet : relancez le build serveur." }

    if ($SkipService) {
        Write-Host ""
        Write-Host "Installation de $InstanceName terminee (fichiers uniquement, service ignore : -SkipService)." -ForegroundColor Green
        Write-Host "  Dossier    : $DestFolder"
        Write-Host "  Dossier -u : $DataDir"
        Write-Host "  Service    : non installe (-SkipService)"
        return
    }

    # ------------------------ Service Windows NSSM -----------------------

    Write-Step "Creation du service $ServiceName"

    $NodeExe   = Join-Path $KernelDir "node\node.exe"
    $NodeRedJs = Join-Path $KernelDir "node_modules\node-red\red.js"
    foreach ($file in @($NodeExe, $NodeRedJs)) {
        if (-not (Test-Path $file)) { throw "Post-extraction incomplete : $file introuvable. Le kernel sur le partage est peut-etre incomplet : relancez le build serveur." }
    }

    # Surcharges de settings : settings-overrides.txt (une ligne cle=valeur) -> options -D
    $Defines = ""
    $OverridesFile = Join-Path $DataDir "settings-overrides.txt"
    if (Test-Path $OverridesFile) {
        Get-Content $OverridesFile | ForEach-Object {
            $line = $_.Trim()
            if ($line -ne "" -and -not $line.StartsWith("#")) {
                $Defines = "$Defines -D $line"
            }
        }
    }

    # dossier de travail (-u) : node-red-kernel\data\, en chemin absolu
    & $NssmExe install $ServiceName "`"$NodeExe`" `"$NodeRedJs`" -u `"$DataDir`"$Defines"
    & $NssmExe set $ServiceName AppDirectory $KernelDir
    & $NssmExe set $ServiceName DisplayName "Node-RED - Sonceboz Manufacturing ($InstanceName)"
    & $NssmExe set $ServiceName Start SERVICE_AUTO_START
    & $NssmExe set $ServiceName AppStdout (Join-Path $DestFolder "node-red-out.log")
    & $NssmExe set $ServiceName AppStderr (Join-Path $DestFolder "node-red-err.log")
    & $NssmExe set $ServiceName AppExit Default Restart

    # ---------------------- Conflit de port potentiel --------------------

    $UiPort = Get-UiPort $OverridesFile
    Get-ChildItem $DestRoot -Directory -Filter "node-red-instance*" |
        Where-Object { $_.Name -ne "node-red-$InstanceName" } |
        ForEach-Object {
            $otherPort = Get-UiPort (Join-Path $_.FullName "$KernelName\data\settings-overrides.txt")
            if ($otherPort -eq $UiPort) {
                Write-Warning "Le port $UiPort est aussi utilise par $($_.Name). " +
                    "Renseignez un uiPort different dans settings-overrides.txt de $InstanceName."
            }
        }

    # --------------------- Demarrage + verification ----------------------

    Write-Step "Demarrage du service $ServiceName"

    Start-Service -Name $ServiceName

    $deadline = (Get-Date).AddSeconds(90)
    do {
        Start-Sleep -Seconds 2
        $service = Get-Service -Name $ServiceName
    } while ($service.Status -ne "Running" -and (Get-Date) -lt $deadline)

    if ($service.Status -ne "Running") {
        throw "Le service $ServiceName n'est pas demarre (statut : $($service.Status)). Consultez node-red-err.log dans $DestFolder."
    }

    # l'editeur doit repondre sur le port declare (premier demarrage parfois lent)
    $httpOk = $false
    $deadline = (Get-Date).AddSeconds(60)
    while (-not $httpOk -and (Get-Date) -lt $deadline) {
        try {
            Invoke-WebRequest -Uri "http://localhost:$UiPort" -UseBasicParsing -TimeoutSec 5 | Out-Null
            $httpOk = $true
        } catch {
            Start-Sleep -Seconds 3
        }
    }
    if ($httpOk) {
        Write-Host "Node-RED repond sur http://localhost:$UiPort" -ForegroundColor Green
    } else {
        Write-Warning "Le service tourne mais http://localhost:$UiPort ne repond pas (apres 60 s). Consultez node-red-out.log dans $DestFolder."
    }

    Write-Host ""
    Write-Host "Installation de $InstanceName terminee." -ForegroundColor Green
    Write-Host "  Dossier        : $DestFolder"
    Write-Host "  Service        : $ServiceName (demarrage auto)"
    Write-Host "  Dossier -u     : $DataDir"
    Write-Host "  Editeur        : http://localhost:$UiPort"
}
finally {
    if (Test-Path $StagingDir) { Remove-Item $StagingDir -Recurse -Force -ErrorAction SilentlyContinue }
}
