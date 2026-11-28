<#
.SYNOPSIS
    Construction du kernel Node-RED offline (cote serveur).

.DESCRIPTION
    Telecharge Node.js (ZIP win-x64, non installe), installe Node-RED et les nodes
    de la palette dans un dossier dedie "node-red-kernel", ajoute nssm.exe,
    compresse le tout en ZIP et copie le resultat sur le partage serveur :
        \\<partage>\node-red\
            node-red-kernel\       (kernel decomprime)
            node-red-kernel.zip    (kernel compresse, recupere par les PC edge)
            7zip\                  (7-Zip portable : compression ici, extraction sur les edge)

    Requis : PowerShell 5, acces Internet, acces en ecriture au partage.

    Lance sans parametre, le script affiche un menu :
        [C] Build complet       : tout reconstruire depuis zero (reproductible)
        [N] Mise a jour du ZIP  : reutilise le kernel, resynchronise custom-nodes\
                                  puis recompresse (rapide)

    Le commutateur -ReuseKernel est l'equivalent scripte du choix [N].
    En mode [N], les modifications de nodes.json ou de settings ne sont
    PAS appliquees : elles exigent un build complet.

.NOTES
    Ce script est idempotent : il reconstruit le kernel depuis zero a chaque execution.
    Les binaires telecharges sont mis en cache dans dist\ (reutilises s'ils existent deja).
#>

#Requires -Version 5

[CmdletBinding()]
param(
    # usage scripte (sans menu) : equivalent du choix [N] du menu — reutilise
    # build\node-red-kernel existant, resynchronise custom-nodes\ puis recompresse
    [switch]$ReuseKernel
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"   # accelere Invoke-WebRequest sous PS5

# ----------------------------- Configuration -----------------------------

# Versions epinglees (Node-RED 5.x requiert Node.js >= 22.9, cf. https://nodered.org/docs/faq/node-versions)
$NodeRedVersion  = "5.0.10"
$NodeVersion     = "24.22.3"
$NodeArch        = "x64"                 # PC edge : tout x64
$SevenZipVersion = "2501"                # version du paquet "extra" 7-Zip (7z<version>-extra.7z)

$NodesFile   = Join-Path $PSScriptRoot "nodes.json"          # ["nom@x.y.z", ...]
# TEST local : le "partage" est simule par le dossier Serveur du projet.
# En production, remplacer par : \\serveur\partage\node-red
$ShareTarget = Join-Path $PSScriptRoot "Serveur"

$KernelName   = "node-red-kernel"
$DistDir      = Join-Path $PSScriptRoot "dist"               # cache des binaires telecharges
$BuildDir     = Join-Path $PSScriptRoot "build"              # dossier de travail (reconstruit a chaque run)
$KernelDir    = Join-Path $BuildDir $KernelName
$ZipPath      = Join-Path $BuildDir "$KernelName.zip"

$NodeZipUrl   = "https://nodejs.org/dist/v$NodeVersion/node-v$NodeVersion-win-$NodeArch.zip"
$NssmZipUrl   = "https://nssm.cc/release/nssm-2.24.zip"
$SevenZrUrl   = "https://www.7-zip.org/a/7zr.exe"            # standalone 7z (format .7z uniquement)
$SevenZipUrl  = "https://www.7-zip.org/a/7z$SevenZipVersion-extra.7z"  # contient 7za.exe (supporte le zip)

# ------------------------------- Fonctions -------------------------------

function Write-Step([string]$Message) {
    Write-Host ""
    Write-Host "=== $Message ===" -ForegroundColor Cyan
}

function Get-Download([string]$Url, [string]$DestFile) {
    if (Test-Path $DestFile) {
        Write-Host "Deja en cache : $DestFile"
    } else {
        Write-Host "Telechargement : $Url"
        Invoke-WebRequest -Uri $Url -OutFile $DestFile -UseBasicParsing
    }
    if (-not (Test-Path $DestFile)) {
        throw "Telechargement echoue : $Url"
    }
}

# ------------------------------ Pre-requis -------------------------------

Write-Step "Pre-requis"

if (-not (Test-Path $NodesFile)) {
    throw "Fichier nodes.json introuvable : $NodesFile"
}
$Nodes = Get-Content $NodesFile -Raw | ConvertFrom-Json
if (-not $Nodes -or $Nodes.Count -eq 0) {
    throw 'nodes.json est vide ou invalide (tableau attendu, ex. ["node-red-contrib-modbus@5.44.0"])'
}
Write-Host "$($Nodes.Count) nodes de la palette a installer."

# ------------------------- Choix du mode (menu) ---------------------------

# menu interactif sauf si -ReuseKernel est passe (usage scripte : choix [N])
if ($ReuseKernel) {
    $Mode = "Reuse"
}
else {
    Write-Host ""
    Write-Host "=== Build du kernel Node-RED ===" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  [C] Build complet : tout reconstruire (Node.js, Node-RED, palette, nodes perso)"
    Write-Host "  [N] Mise a jour du ZIP : resynchronise custom-nodes\ puis recompresse (kernel reutilise)"
    Write-Host "  [Q] Quitter"
    $answer = Read-Host "Choix (vide = Q)"
    switch -Wildcard ($answer) {
        'C*' { $Mode = "Complet" }
        'N*' { $Mode = "Reuse" }
        default { Write-Host "Annule : aucune modification."; exit 0 }
    }
}

foreach ($dir in @($DistDir, $BuildDir)) {
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
}

if ($Mode -ne "Complet") {
    # kernel existant requis, et il doit etre complet, sinon erreur claire
    Write-Step "Reutilisation du kernel existant : $KernelDir"
    $required = @(
        (Join-Path $KernelDir "node\node.exe"),
        (Join-Path $KernelDir "node_modules\node-red\red.js"),
        (Join-Path $KernelDir "nssm.exe"),
        (Join-Path $KernelDir "data"))
    foreach ($item in $required) {
        if (-not (Test-Path $item)) {
            throw "Reutilisation impossible : $item introuvable. Le kernel n'a jamais ete construit ou est incomplet : lancer le build complet (choix [C])."
        }
    }
    Write-Host "Kernel valide (Node.js, Node-RED, palette et data conserves tels quels)."
}
else {
    # reconstruit le kernel a chaque run pour un resultat reproductible
    if (Test-Path $BuildDir) { Remove-Item $BuildDir -Recurse -Force }
    New-Item -ItemType Directory -Path $KernelDir | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $KernelDir "data") | Out-Null
}

# --------------------- Telechargement des binaires -----------------------

Write-Step "Telechargement des binaires (cache : dist\)"

$NodeZipFile = Join-Path $DistDir "node-v$NodeVersion-win-$NodeArch.zip"
$NssmZipFile = Join-Path $DistDir "nssm-2.24.zip"
$SevenZrFile = Join-Path $DistDir "7zr.exe"
$SevenZipFile = Join-Path $DistDir "7z$SevenZipVersion-extra.7z"

Get-Download $NodeZipUrl  $NodeZipFile
Get-Download $NssmZipUrl  $NssmZipFile
Get-Download $SevenZrUrl  $SevenZrFile
Get-Download $SevenZipUrl $SevenZipFile

# --------------------------- Extraction 7-Zip ----------------------------

Write-Step "Preparation de 7-Zip portable"

$SevenZipDir = Join-Path $BuildDir "7zip"
# -Force : le dossier peut deja exister en mode -ReuseKernel (kernel conserve)
New-Item -ItemType Directory -Path $SevenZipDir -Force | Out-Null
$SevenZrExtract = Join-Path $BuildDir "7z-extract"

# 7zr.exe (format .7z) sert uniquement a extraire le paquet "extra" qui contient 7za.exe
& $SevenZrFile x $SevenZipFile "-o$SevenZrExtract" -y | Out-Null
if ($LASTEXITCODE -ne 0) { throw "Extraction du paquet 7-Zip extra echouee" }

# 7za.exe est autonome et supporte la creation/extraction de fichiers .zip ;
# il est publie sous le nom 7z.exe pour rester coherent avec le script edge
Copy-Item (Join-Path $SevenZrExtract "7za.exe") (Join-Path $SevenZipDir "7z.exe") -Force
Write-Host "7-Zip portable pret : $SevenZipDir\7z.exe"

# ------------------------ Extraction Node.js / NSSM ----------------------

if ($Mode -ne "Complet") {
    Write-Host "Etapes d'installation ignorees (kernel reutilise)."
}
else {

Write-Step "Extraction de Node.js et NSSM"

$NodeExtract = Join-Path $BuildDir "node-extract"
Expand-Archive -Path $NodeZipFile -DestinationPath $NodeExtract -Force
$NodeSource = Join-Path $NodeExtract "node-v$NodeVersion-win-$NodeArch"
if (-not (Test-Path $NodeSource)) { throw "Archive Node.js inattendue : $NodeSource introuvable" }
Move-Item $NodeSource (Join-Path $KernelDir "node")
Write-Host "Node.js v$NodeVersion ($NodeArch) -> node-red-kernel\node\"

$NssmExtract = Join-Path $BuildDir "nssm-extract"
Expand-Archive -Path $NssmZipFile -DestinationPath $NssmExtract -Force
$NssmExe = Join-Path $NssmExtract "nssm-2.24\win64\nssm.exe"
if (-not (Test-Path $NssmExe)) { throw "nssm.exe introuvable dans l'archive NSSM" }
Copy-Item $NssmExe (Join-Path $KernelDir "nssm.exe") -Force
Write-Host "nssm.exe -> node-red-kernel\nssm.exe"

# ------------------- Installation de Node-RED + palette ------------------

Write-Step "Installation de Node-RED $NodeRedVersion (instance dediee)"

$NodeDir = Join-Path $KernelDir "node"
$NpmCmd  = Join-Path $NodeDir "npm.cmd"
# prefixe l'instance dediee au PATH du processus courant uniquement (jamais le PATH machine/utilisateur)
# test d'appartenance pour rester idempotent en cas de double execution dans la meme session
if (($env:PATH -split ';') -notcontains $NodeDir) {
    $env:PATH = "$NodeDir;$env:PATH"
}

# Node-RED installe a la racine du kernel : node-red-kernel\node_modules\node-red\
& $NpmCmd install --prefix $KernelDir "node-red@$NodeRedVersion" --no-audit --no-fund
if ($LASTEXITCODE -ne 0) { throw "npm install node-red a echoue (code $LASTEXITCODE)" }
if (-not (Test-Path (Join-Path $KernelDir "node_modules\node-red\red.js"))) {
    throw "Installation de Node-RED incomplete : red.js introuvable"
}
Write-Host "Node-RED $NodeRedVersion installe."

Write-Step "Installation des nodes de la palette"

# Les nodes sont installes dans le userDir (data\node_modules) : c'est la que
# Node-RED charge la palette au demarrage.
$DataDir = Join-Path $KernelDir "data"
& $NpmCmd install --prefix $DataDir @Nodes --no-audit --no-fund
if ($LASTEXITCODE -ne 0) { throw "npm install des nodes de la palette a echoue (code $LASTEXITCODE)" }
Write-Host "$($Nodes.Count) nodes installes dans data\node_modules\."

# -------------------------- Fichiers de settings -------------------------

Write-Step "Configuration du dossier data\"

# settings.js par defaut fourni avec Node-RED (personnalisable avant compression)
Copy-Item (Join-Path $KernelDir "node_modules\node-red\settings.js") (Join-Path $DataDir "settings.js") -Force

# Surcharges de settings : une ligne cle=valeur, converties en options -D au demarrage
$OverridesFile = Join-Path $DataDir "settings-overrides.txt"
if (-not (Test-Path $OverridesFile)) {
    @(
        "# Surcharges de settings Node-RED : une ligne cle=valeur par surcharge"
        "# Converties en options -D dans la commande de demarrage du service (script edge)"
        "# Exemples :"
        "# uiPort=1881"
        "# httpAdminRoot=/admin"
        "# credentialSecret=changez-cette-valeur"
        ""
    ) | Set-Content -Path $OverridesFile -Encoding UTF8
    Write-Host "settings-overrides.txt initialise (template vide)."
} else {
    Write-Host "settings-overrides.txt conserve."
}

} # fin if ($Mode -ne "Complet") : etapes d'installation executees en mode complet uniquement

# ------------------- Nodes personnalisees (custom-nodes\) ------------------

# executee en mode Complet (apres l'installation de la palette) et en mode Reuse
# (c'est le principal interet du mode rapide). Nodes internes non publiees sur
# npm : copiees telles quelles dans data\node_modules\ (emplacement standard que
# Node-RED scanne au demarrage). Le build prend toujours le contenu courant de
# custom-nodes\, sans epinglage de version : la version fait foi est celle du
# package.json.
Write-Step "Nodes personnalisees (custom-nodes\)"

$CustomNodesDir = Join-Path $PSScriptRoot "custom-nodes"
$DataDir = Join-Path $KernelDir "data"
if (Test-Path $CustomNodesDir) {
    $customPkgs = @(Get-ChildItem $CustomNodesDir -Directory |
        Where-Object { Test-Path (Join-Path $_.FullName "package.json") })
    foreach ($pkg in $customPkgs) {
        $manifest = Get-Content (Join-Path $pkg.FullName "package.json") -Raw | ConvertFrom-Json
        $target = Join-Path $DataDir ("node_modules\" + $manifest.name)
        # robocopy /MIR : synchro exacte + insensible aux longs chemins
        & robocopy $pkg.FullName $target /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
        if ($LASTEXITCODE -gt 7) { throw "Copie de la node personnalisee $($manifest.name) echouee (robocopy code $LASTEXITCODE)" }
        Write-Host "$($manifest.name)@$($manifest.version) -> data\node_modules\$($manifest.name)"
    }
    if ($customPkgs.Count -eq 0) { Write-Host "Dossier custom-nodes\ present mais sans node valide (package.json attendu par node)." }
} else {
    Write-Host "Aucun dossier custom-nodes\ : etape ignoree."
}

# ---------------------- Flows par defaut (default-flow\) --------------------

# data\ du kernel du build est le template de chaque nouvelle instance : le
# flows.json de reference (default-flow\) est recopie avant compression, dans
# les deux modes (Complet et Reuse) — il prime sur tout flows.json local.
Write-Step "Flows par defaut (default-flow\)"

$DefaultFlowFile = Join-Path $PSScriptRoot "default-flow\flows.json"
if (Test-Path $DefaultFlowFile) {
    Copy-Item $DefaultFlowFile (Join-Path $KernelDir "data\flows.json") -Force
    Write-Host "default-flow\flows.json -> data\flows.json"
} else {
    Write-Host "default-flow\flows.json introuvable : pas de flows par defaut dans le kernel."
}

# script de lancement manuel, livre dans le kernel (disponible sur le PC edge) ;
# la desinstallation se fait via install-node-red.ps1 -Uninstall
# (recopie aussi en mode -ReuseKernel pour resynchroniser une modification)
Copy-Item (Join-Path $PSScriptRoot "start-node-red.ps1") (Join-Path $KernelDir "start-node-red.ps1") -Force

# ------------------------------ Compression ------------------------------

Write-Step "Compression du kernel"

$SevenZipExe = Join-Path $SevenZipDir "7z.exe"
# ZIP supprime avant compression : 7z a en mode "update" ne supprime pas les
# entrees disparues du kernel, ce qui laisserait des fichiers obsolets dans
# l'archive (important en mode -ReuseKernel ou le kernel evolue entre deux runs)
if (Test-Path $ZipPath) { Remove-Item $ZipPath -Force }
& $SevenZipExe a -tzip $ZipPath (Join-Path $BuildDir "$KernelName/") -bso0
if ($LASTEXITCODE -ne 0) { throw "Compression 7-Zip echouee (code $LASTEXITCODE)" }
Write-Host "Archive creee : $ZipPath ($([math]::Round((Get-Item $ZipPath).Length / 1MB, 1)) Mo)"

# Empreinte SHA-256 du ZIP : verifiee par le script d'installation sur les PC edge
$ZipHash  = (Get-FileHash -Path $ZipPath -Algorithm SHA256).Hash
$HashFile = "$ZipPath.sha256"
"$ZipHash  $KernelName.zip" | Set-Content -Path $HashFile -Encoding ASCII
Write-Host "SHA-256 : $ZipHash"

# ----------------------------- Copie partage -----------------------------

Write-Step "Copie vers le partage serveur : $ShareTarget"

if (-not (Test-Path $ShareTarget)) {
    New-Item -ItemType Directory -Path $ShareTarget -Force | Out-Null
}
# kernel decomprime, ZIP, empreinte SHA-256 et dossier 7zip au meme niveau
# robocopy /MIR : gere les chemins > 260 caracteres (Copy-Item PS5 echoue) et
# synchronise le dossier cible (ecrase l'ancien contenu) au lieu de copier en
# sous-dossier si la destination existe deja. Codes 0-7 = succes pour robocopy.
$KernelTarget = Join-Path $ShareTarget $KernelName
& robocopy $KernelDir $KernelTarget /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -gt 7) { throw "Copie du kernel vers le partage echouee (code $LASTEXITCODE)" }
Copy-Item $ZipPath $ShareTarget -Force
Copy-Item $HashFile $ShareTarget -Force
Copy-Item $SevenZipDir (Join-Path $ShareTarget "7zip") -Recurse -Force

# ------------------------------- Resume ----------------------------------

Write-Host ""
Write-Host "Build termine." -ForegroundColor Green
Write-Host "Contenu mis a disposition sur $ShareTarget :"
Write-Host "  node-red-kernel\            kernel complet (node\, data\, nssm.exe, nodes.json)"
Write-Host "  node-red-kernel.zip         archive a deployer sur les PC edge"
Write-Host "  node-red-kernel.zip.sha256  empreinte SHA-256, verifiee par le script edge"
Write-Host "  7zip\                       7-Zip portable (extraction sur les PC edge)"
Write-Host ""
Write-Host "Prochaine etape : install-node-red.ps1 sur chaque PC edge."
