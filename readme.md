# Node-RED Installer

## Process

1. **Create an installation script** that installs a specific version of Node-RED.

2. **Node.js Dedicated Instance**: This version of Node-RED must run on a dedicated Node.js instance for this folder. This means Node.js should be downloaded but **not** installed system-wide.

3. **Version Dependency**: The Node.js version to download depends on the Node-RED version you want to install.

## Key Points

- Node.js is downloaded separately for the folder, not installed globally
- Node-RED and Node.js versions are coupled: the Node.js version must match the Node-RED version requirements

## Arborescence

Le projet utilise un dossier `node-red-kernel` structuré ainsi :

```
node-red-kernel/
├── node/           # Instance Node.js dédiée (téléchargée, non installée)
└── data/           # Données Node-RED (flows, settings, etc.)
```

## Démarrage

Au lancement, Node-RED est démarré avec l'option `-u` pointant vers le dossier `data` :

```
node-red -u "./data"
```

*Assurez-vous que le chemin vers le dossier `data` est absolu ou relatif depuis le dossier `node-red-kernel`.*

## Nodes de la palette

Le script peut contenir une liste de nodes à installer pour qu'ils soient disponibles dans la palette Node-RED. Le format recommandé est un fichier `nodes.json` contenant un tableau JSON :

```json
[
  "node-red-node-firestore",
  "node-red-node-mongodb", 
  "node-red-node-email",
  "node-red-contrib-modbus",
  "node-red-contrib-ftp",
  "node-red-contrib-opcua",
  "node-red-contrib-mssql-plus",
  "node-red-node-mysql",
  "node-red-contrib-postgresql",
  "node-red-contrib-s7"
]
```

Ou une liste newline séparée dans un fichier `nodes.txt` :

## Compression

À la fin du script, l'intégralité du dossier `node-red-kernel` est compressé en un fichier ZIP pour le déploiement :

### Option 1 : 7-Zip portable (recommandé pour la performance)
Télécharger `7z.exe` portable depuis https://www.7-zip.org/download.html
L'exécutable doit être disponible au moment de la compression (ou inclus dans le dossier d'installation).

```powershell
# Windows PowerShell 5+ compatible avec 7-Zip
& "7z.exe" a -tzip node-red-kernel.zip node-red-kernel/
```

*Avantage : Compression rapide et optimisée avec beaucoup de petits fichiers, meilleur taux de compression.*

### Option 2 : PowerShell natif (sans dépendance externe)
```powershell
# Windows PowerShell 5+ compatible
Compress-Archive -Path "node-red-kernel/*" -DestinationPath "node-red-kernel.zip"
```

*Attention : Peut être plus lent avec énormément de petits fichiers.*

### Déploiement sur les PC Edge

Le fichier `node-red-kernel.zip` ainsi créé est copié sur chaque PC edge et décompressé à la racine du dossier d'installation :

```powershell
# Décompression sur le PC edge (PowerShell 5)
Expand-Archive -Path "node-red-kernel.zip" -DestinationPath "C:\Program Files\node-red-kernel"
```

*Ou en ligne de commande 7-Zip :*

```
7z x node-red-kernel.zip -oC:\Program Files\node-red-kernel
```

Le dossier résultant contient :
- `node/` : Instance Node.js dédiée
- `data/` : Données Node-RED (flows, settings)
- Tous les nodes de la palette installés

## Installation sur les PC Edge

Le script d'installation sur les PC edge a pour but de déployer le bundle offline créé précédemment. Il effectue les opérations suivantes :

1. **Copie de 7-Zip portable** : Télécharge ou utilise l'exécutable `7z.exe` portable placé à côté du script
2. **Copie du fichier ZIP** : Transfère `node-red-kernel.zip` vers le dossier de destination
3. **Décompression** : Extrait le contenu dans le dossier cible

### Script d'installation PowerShell 5

```powershell
# Définition des chemins
$zipSource = "C:\chemin\vers\node-red-kernel.zip"        # Source locale du ZIP
$7zSource = "C:\chemin\vers\7z.exe"                      # Source de l'exécutable 7-Zip
$destFolder = "C:\programData\Sonceboz Manufacturing\node-red-instance1"

# Création du dossier de destination si inexistant
if (-not (Test-Path $destFolder)) {
    New-Item -ItemType Directory -Path $destFolder | Out-Null
}

# Copie de 7-Zip portable
if (Test-Path $7zSource) {
    Copy-Item -Path $7zSource -Destination $destFolder -Force
    Write-Host "7z.exe copié vers $destFolder"
} else {
    Write-Warning "7z.exe introuvable à $7zSource"
}

# Copie du fichier ZIP
if (Test-Path $zipSource) {
    Copy-Item -Path $zipSource -Destination (Join-Path $destFolder "node-red-kernel.zip") -Force
    Write-Host "node-red-kernel.zip copié vers $destFolder"
} else {
    Write-Warning "node-red-kernel.zip introuvable à $zipSource"
}

# Décompression du fichier ZIP
$zipPath = Join-Path $destFolder "node-red-kernel.zip"
if (Test-Path $zipPath) {
    # Méthode 1 : 7-Zip en ligne de commande
    & "$destFolder\7z.exe" x "$zipPath" -o"$destFolder" -y
    Write-Host "Décompression terminée vers $destFolder"
    
    # Méthode 2 : PowerShell natif (fallback)
    # Expand-Archive -Path $zipPath -DestinationPath $destFolder
} else {
    Write-Warning "Fichier ZIP introuvable après copie"
}

# Création du service Windows "Node-Red"
$serviceName = "Node-Red"
$serviceDisplayName = "Node-RED - Sonceboz Manufacturing"
$nodeFolder = Join-Path $destFolder "node-red-kernel"
# Chemin vers le démarrage de Node-RED (à adapter selon configuration)
$nodeStartup = "cmd /c cd /d `"$nodeFolder`" && node-red -u "./data""

# Vérifier si le service existe déjà (PowerShell 5 compatible)
$serviceExists = $false
try {
    $getService = Get-Service -Name $serviceName -ErrorAction Stop
    $serviceExists = $true
} catch {
    # Service n'existe pas
}

if ($serviceExists) {
    Write-Host "Le service Windows '$serviceName' existe déjà"
    # Optionnel : redémarrer le service
    # Restart-Service -Name $serviceName
} else {
    # Créer le service avec sc.exe (toujours disponible sous Windows)
    & sc.exe create $serviceName binPath= "$nodeStartup" start= auto DisplayName= "$serviceDisplayName"
    Write-Host "Service Windows '$serviceName' créé avec succès"
    
    # Démarrer le service automatiquement
    & sc.exe start $serviceName
    Write-Host "Service Windows '$serviceName' démarré"
    
    # Note : La première exécution peut prendre du temps le temps du démarrage de Node.js
}

Write-Host "Installation de node-red-instance1 terminée"
Write-Host ""
Write-Host "Structure du dossier installé :"
Write-Host "  node/           - Instance Node.js dédiée"
Write-Host "  data/          - Données Node-RED (flows, settings)"
Write-Host "  7z.exe         - Outil de compression"
```

### Déploiement

Ce script peut être exécuté via :
- GPO (Group Policy Objects)
- SCCM (System Center Configuration Manager)
- Scripts de démarrage Windows
- Outreach tools (Ansible, PowerShell Remoting)

**Note importante :** Le compte d'exécution doit avoir les droits d'écriture sur `C:\programData\Sonceboz Manufacturing\`.

### Vérification de l'installation

Après exécution, vérifier que le dossier contient :
- `node/` avec les fichiers Node.js
- `data/` avec les flows et settings Node-RED
- `7z.exe` pour les futures compressions
- `node-red-kernel` extrait contenant la structure complète
```

*Le script est compatible PowerShell 5 et cible spécifiquement Windows 10/11 IoT LTSC.*

## References

- [Node-RED Supported Node versions](https://nodered.org/docs/faq/node-versions)