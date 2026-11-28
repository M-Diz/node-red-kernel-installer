# Node-RED Installer — déploiement offline

## Objectif

Créer une installation **100 % offline** de Node-RED pour des PC edge Windows (10/11 IoT LTSC) sans accès Internet, en deux scripts PowerShell 5 :

1. **Script serveur** (`build-node-red-kernel.ps1`) : installe Node-RED dans un dossier sur un serveur, avec la personnalisation (Node.js dédié + nodes de la palette), puis compresse le dossier en ZIP prêt à être copié.
2. **Script PC edge** (`install-node-red.ps1`) : sur chaque PC edge, copie le ZIP **depuis le partage serveur** (avec un dossier `7zip` placé à côté du ZIP, pour pouvoir le décompresser), vérifie son intégrité, le décompresse et installe un service Windows **`Node-Red-instance1`** (via NSSM). Plusieurs instances peuvent coexister sur un même PC (cf. *Multi-instances*).

## Vue d'ensemble

```
[Script serveur]                          [PC edge x N]
build-node-red-kernel.ps1                 install-node-red.ps1
        │                                          │
        ▼                                          ▼
  node-red-kernel/        --ZIP + 7zip-->   copie du ZIP et du
  (Node.js dédié,                           dossier 7zip depuis
   Node-RED, palette,                       \\serveur\partage
   Node-RED, palette,                            │
   NSSM, nodes.json)                             ▼
        │                                  extraction dans
        ▼                                  C:\ProgramData\Sonceboz Manufacturing\node-red-instance1
  node-red-kernel.zip                            │
  → à copier sur                                 ▼
    le partage serveur                     service Windows "Node-Red-instanceX"
                                           (NSSM → node-red -u data)
```

## Versions épinglées

Les versions sont fixées en tête du script serveur et doivent rester cohérentes entre elles :

| Composant   | Version   | Note                                                        |
|-------------|-----------|-------------------------------------------------------------|
| Node-RED    | 5.0.10    | Dernière 5.x                                                |
| Node.js     | 24.22.3   | LTS, recommandé par Node-RED (minimum requis : Node 22.9)   |
| NSSM        | 2.24      | Wrapper de service Windows (inclus dans le kernel)          |

- Node.js est **téléchargé en archive ZIP** (pas d'installateur système) : instance dédiée au dossier, sans impact sur le reste du PC.
- La version de Node.js dépend de la version de Node-RED voulue — cf. [Node-RED Supported Node versions](https://nodered.org/docs/faq/node-versions) : Node-RED 5.x requiert Node.js ≥ 22 et recommande la LTS Node 24.x.

## Étape 1 — Script serveur : `build-node-red-kernel.ps1`

Exécuté une fois sur le serveur (ou un PC de build), dans un dossier de travail. Il effectue :

1. **Téléchargement automatique des binaires** (mis en cache dans `dist\`) : archive ZIP Node.js win-x64 (PC edge tous x64), `nssm.exe`, et 7-Zip portable (7zr.exe + paquet extra → publié sous le nom `7z.exe`).
2. **Téléchargement de Node.js** (ZIP win-x64) dans `node-red-kernel/node/`.
3. **Installation de Node-RED** avec cette instance Node.js dédiée (npm local au dossier, sans installation globale).
4. **Installation des nodes de la palette** depuis un fichier `nodes.json` (versions épinglées `nom@x.y.z`, installés dans `data/node_modules` — le userDir).
5. **Initialisation de `data/`** : `settings.js` par défaut (copié depuis le package) + template `settings-overrides.txt` + `flows.json` de référence (copié depuis `default-flow\flows.json` avant chaque compression, dans tous les modes).
6. **Inclusion de NSSM** (`nssm.exe`) dans le kernel, nécessaire à l'étape 2.
7. **Compression** du dossier `node-red-kernel` en `node-red-kernel.zip`.
8. **Copie du kernel, du ZIP et du dossier 7zip sur le partage serveur** (ex. `\\serveur\partage\node-red\`), d'où les PC edge les récupéreront.

### Modes d'exécution du script serveur

Lancé sans paramètre, le script affiche un menu de choix :

| Choix | Mode | Ce qu'il fait | Durée indicative |
|---|---|---|---|
| `[C]` | Build complet | Tout reconstruire depuis zéro (reproductible) : Node.js, Node-RED, palette, nodes personnalisées, ZIP | ~10 min |
| `[N]` | Mise à jour du ZIP | Réutilise le kernel existant (`build\node-red-kernel\`), resynchronise `custom-nodes\`, recompresse | ~3 min |
| `[Q]` | Quitter | Aucune modification | — |

- Le commutateur `-ReuseKernel` est l'équivalent scripté du choix `[N]` (usage sans menu).
- En mode `[N]`, les modifications de `nodes.json` ou de `settings.js` ne sont **pas** appliquées : elles exigent un build complet `[C]`.
- Après une modification des sources dans `custom-nodes/`, le choix `[N]` suffit pour régénérer le ZIP.

Variables en tête de script :

```powershell
$NodeRedVersion = "5.0.10"
$NodeVersion    = "24.22.3"
$NodesFile      = ".\nodes.json"
$ShareTarget    = "\\serveur\partage\node-red\"   # destination du ZIP et du dossier 7zip sur le serveur
```

### Arborescence du kernel

```
node-red-kernel/
├── node/           # Instance Node.js dédiée (téléchargée, non installée)
├── data/           # Dossier de travail Node-RED (-u) : settings.js, flows.json, nodes de la palette
│   └── settings-overrides.txt   # Surcharges de settings (une ligne clé=valeur), passées en -D
├── nssm.exe        # Wrapper de service Windows (utilisé par le script edge)
├── start-node-red.ps1  # Lancement manuel de l'instance (disponible sur le PC edge)
└── nodes.json      # Liste des nodes de la palette installés
```

> **Note :** le dossier `7zip` n'est **pas** dans le kernel. Comme le kernel est lui-même compressé dans le ZIP, 7-Zip ne pourrait pas servir à décompresser le ZIP qui le contient (œuf et poule). Il est donc placé **sur le partage, au même niveau que le kernel et le ZIP**, et sert à la compression (script serveur) comme à l'extraction (script edge).

### Contenu du partage serveur

Le dossier `7zip` est utilisé **deux fois** : par le script serveur pour compresser, puis par le script edge pour décompresser. Les trois éléments sont au même niveau :

```
\\serveur\partage\node-red\
├── node-red-kernel/           # Kernel décompressé (Node.js dédié, Node-RED, palette, nssm.exe)
├── node-red-kernel.zip        # Kernel compressé, récupéré par les PC edge
├── node-red-kernel.zip.sha256 # Empreinte SHA-256 du ZIP, vérifiée par le script edge
└── 7zip/
    ├── 7z.exe          # 7-Zip portable : compression (serveur) et extraction (edge)
    └── 7z.dll
```

### Nodes de la palette

Fichier `nodes.json` (tableau JSON) — **versions épinglées** au format `nom@x.y.z` pour un build reproductible (npm installe exactement ces versions) :

```json
[
  "node-red-node-email@1.20.4",
  "node-red-contrib-modbus@5.44.0",
  "node-red-contrib-opcua@2.27.0"
]
```

*(Les versions ci-dessus sont des exemples de format — compléter avec les versions réellement souhaitées. Alternative possible : `nodes.txt` avec une entrée `nom@x.y.z` par ligne.)*

### Nodes personnalisées « Sonceboz »

Les nodes développées en interne sont regroupées dans un package `node-red-contrib-sonceboz-i4`, copié directement dans `node-red-kernel/data/node_modules/` (chargées par Node-RED sans passage par npm).

Charte graphique commune à toutes ces nodes, appliquée dans l'éditeur :

| Élément                       | Valeur                            |
|-------------------------------|-----------------------------------|
| Couleur de fond de la node    | Rouge `rgb(226,0,26)`             |
| Couleur du texte              | Blanc                             |
| Catégorie de la palette       | `Sonceboz` (regroupement dédié)   |

Le code source du package est maintenu dans `custom-nodes/node-red-contrib-sonceboz-i4/` du dépôt, puis copié tel quel dans `data/node_modules/` par le script serveur.

Le flow par défaut livré avec chaque instance est maintenu dans `default-flow/flows.json` du dépôt (issu de l'instance de référence) ; le script serveur le copie dans `node-red-kernel/data/flows.json` avant compression. Il ne contient aucune credential — voir plus bas la précaution à prendre si cela change un jour.

#### Node `global-export`

À chaque message reçu sur son entrée, exporte l'intégralité du contexte global dans `global-back.json`, à la racine du dossier de travail Node-RED (`node-red-kernel/data/`), au format JSON compact. Le message d'entrée est réémis en sortie.

Fiabilité de l'export (aucune donnée corrompue en cas d'incident) :

- **Écriture atomique** : écriture dans un fichier temporaire (`*.tmp`) + `fsync`, puis `rename` par-dessus la cible — jamais d'écriture directe dans `global-back.json` ;
- **Vérification avant remplacement** : le temporaire est relu et validé (identique au contenu écrit, JSON parseable) avant le `rename` ; en cas d'échec, il est supprimé et l'ancien fichier reste intact ;
- **Sérialisation protégée** : valeurs cycliques, `BigInt`, fonctions, `RegExp` et `Buffer` sont converties (marqueurs `[Circular]`, `[Function]`…) au lieu de faire échouer l'export.

Le fichier produit contient les clés du contexte global sous `data`, avec un en-tête `exportedAt` / `keyCount` / `exporterVersion` :

```json
{"exportedAt":"...","exporterVersion":"0.1.0","keyCount":2,"data":{"cle1":...,"cle2":...}}
```

#### Node `global-import`

À chaque message reçu sur son entrée, remplace **totalement** le contexte global par le contenu de `global-back.json` (même fichier que `global-export`, à la racine du dossier de travail Node-RED). Le message d'entrée est réémis en sortie ; seules les clés du fichier subsistent dans le contexte (les clés absentes du fichier sont supprimées).

Chaîne de vérification (aucune donnée corrompue en cas d'incident) :

1. **Validation complète avant toute modification** : lecture du fichier, `JSON.parse`, contrôle strict du format produit par `global-export` (en-têtes `exporterVersion`, `exportedAt`, `keyCount` + section `data`, cohérence `keyCount` / nombre réel de clés). Tout écart → erreur, **contexte intact** ;
2. **Pose avant suppression** : toutes les valeurs du fichier sont d'abord écrites dans le contexte ; les clés actuelles absentes du fichier ne sont supprimées qu'ensuite — un échec en cours de pose laisse les données précédentes relisibles, un nouvel import complète l'opération ;
3. **Vérification finale par relecture** : chaque clé est relue depuis le contexte et comparée à la valeur du fichier, et il est vérifié qu'aucune clé superflue ne subsiste. Tout écart → erreur (statut rouge de la node + message sur la sortie debug).

Erreur si le fichier est absent, corrompu, ou non produit par `global-export` (JSON brut refusé) : le contexte n'est jamais modifié.

#### Node `manager`

Nœud de pilotage : reçoit des commandes sur l'entrée et répond sur la sortie. La commande est portée par `msg.payload.a` ; la réponse reprend le payload d'entrée et y ajoute :

- **`r`** (response) : objet résultat de la commande ;
- **`e`** (error) : message d'erreur explicite si la commande est inconnue ou le payload non conforme (objet avec propriété `a` attendu).

Le payload d'entrée n'est jamais modifié (la réponse est une copie augmentée) ; les autres propriétés du message (`topic`, etc.) sont préservées. Un statut vert confirme une commande traitée, un statut jaune signale une réponse en erreur. Les commandes sont déclarées dans une table (`COMMANDS` dans `manager.js`) — extensible pour les futures fonctionnalités.

Commande `get_version` :

```json
// entrée
{"a":"get_version"}
// sortie
{"a":"get_version","r":{"node":"24.22.3","node-red":"5.0.10","node-sbz":"0.3.0"}}
```

| Champ             | Source                                                          |
|-------------------|-----------------------------------------------------------------|
| `r.node`          | Version Node.js de l'instance (`process.version`, sans préfixe) |
| `r."node-red"`    | Version Node-RED de l'instance (`RED.version()`, sans préfixe)  |
| `r."node-sbz"`    | Version du package `node-red-contrib-sonceboz-i4`               |




### Démarrage de Node-RED

Le **dossier de travail de Node-RED** (paramètre `-u`, appelé *userDir*) est **toujours** `node-red-kernel/data/`. C'est là que Node-RED lit et écrit tout ce qui lui est propre :

- `settings.js` : configuration de l'instance
- `flows.json` : les flows déployés
- `.config.nodes.json` et `node_modules/` : les nodes de la palette installés

Node-RED est donc démarré avec l'option `-u` pointant vers ce dossier, **en chemin absolu** :

```
node-red -u "<chemin absolu>\node-red-kernel\data"
```

> Ce chemin est figé une fois pour toutes : le script serveur l'utilise pour la préparation, le script edge l'encode dans le service NSSM (`AppParameters`), et c'est le même dossier `data/` qui est emporté dans le ZIP. Tout écart (chemin relatif, autre dossier) ferait démarrer Node-RED avec des flows ou une palette absents.

Options de personnalisation des settings (complémentaires de `-u`) :

- **`-s, --settings FILE`** : utiliser un fichier de settings personnalisé à la place du `settings.js` du userDir.
- **`-D, --define X=Y`** : surcharger une valeur individuelle du settings en ligne de commande (option répétable), ex. `-D uiPort=1881 -D httpAdminRoot=/admin`.

Dans ce projet, les surcharges sont définies dans un fichier **`node-red-kernel/data/settings-overrides.txt`** : une ligne `clé=valeur` par surcharge (les lignes vides sont ignorées). Node-RED ne lit pas ce fichier lui-même : les scripts le lisent et génèrent autant d'options `-D` dans la commande de démarrage, à la suite du `-u` :

```
node-red -u "<chemin absolu>\node-red-kernel\data" -D uiPort=1881 -D credentialSecret=... 
```

Le script serveur s'en sert pour la préparation, le script edge pour construire les `AppParameters` du service NSSM.

### Compression

En fin de script, tout le dossier `node-red-kernel` est compressé avec le **7-Zip portable du partage** (`\\serveur\partage\node-red\7zip\7z.exe`) — le même qui servira ensuite aux PC edge pour décompresser :

- **Option 1 — 7-Zip portable (recommandé)** : plus rapide et meilleur taux avec beaucoup de petits fichiers.

  ```powershell
  & "7z.exe" a -tzip node-red-kernel.zip node-red-kernel/
  ```

- **Option 2 — PowerShell natif** (sans dépendance externe, plus lent sur les petits fichiers) :

  ```powershell
  Compress-Archive -Path "node-red-kernel" -DestinationPath "node-red-kernel.zip"
  ```

Le `node-red-kernel.zip` résultant est copié sur le partage serveur, **avec le dossier `7zip`** (contenant `7z.exe` portable), prêt à être déployé.

## Étape 2 — Script PC edge : `install-node-red.ps1`

Exécuté sur chaque PC edge (PowerShell 5, Windows 10/11 IoT LTSC). Script complet : [install-node-red.ps1](install-node-red.ps1). Il effectue :

1. **Copie du ZIP, de son empreinte SHA-256 et du dossier `7zip` depuis le partage serveur** : `\\serveur\partage\node-red\` (chemin UNC paramétré). Le dossier `7zip` permet de décompresser sans dépendance préalable sur le PC edge.
2. **Vérification du checksum SHA-256** du ZIP (fichier `.sha256`) — arrêt immédiat si la copie est corrompue.
3. **Gestion d'une instance déjà présente** (cf. *Multi-instances* ci-dessous).
4. **Extraction** du ZIP dans `C:\ProgramData\Sonceboz Manufacturing\node-red-instance1\` avec `7z.exe` (fallback : `Expand-Archive`).
5. **Création du service Windows `Node-Red-instance1`** avec NSSM : le service lance `node.exe` de l'instance dédiée avec `-u node-red-kernel\data`, démarrage automatique, redémarrage en cas de crash, logs.
6. **Détection de conflit de port** entre instances (lecture du `uiPort` de chaque `settings-overrides.txt`).
7. **Démarrage du service** et vérification HTTP (port 1880 par défaut).

### Multi-instances

Le dossier de travail `-u` étant dédié à chaque instance, **plusieurs instances peuvent coexister sur le même PC edge**. Conventions :

| Élément          | Convention                                    | Exemple                                |
|------------------|-----------------------------------------------|----------------------------------------|
| Dossier          | `node-red-<instance>`                         | `...\node-red-instance2`               |
| Service Windows  | `Node-Red-<instance>`                         | `Node-Red-instance2`                   |
| Port éditeur     | `uiPort` dans le `settings-overrides.txt` de l'instance | `uiPort=1881`                |

> **Important :** toutes les instances proviennent du même ZIP, donc avec le même `data/` par défaut (mêmes flows, même `uiPort=1880`). Pour coexister, chaque instance doit avoir un **`uiPort` différent** dans son `settings-overrides.txt` (et idéalement des flows distincts). Le script compare les `uiPort` de toutes les instances présentes et avertit en cas de doublon.

**Si l'instance cible existe déjà** (dossier ou service), le script propose :

```
  [R] Desinstaller puis reinstaller instance1
  [N] Installer dans la prochaine instance libre (instance2, ...)
  [D] Desinstaller une instance existante (au choix)
  [Q] Quitter sans rien modifier (defaut)
```

**Désinstallation sur demande** (sans réinstaller) — le même script, mode `-Uninstall` :

```powershell
.\install-node-red.ps1 -Uninstall -InstanceName instance2 -InstallRoot "..\Edge"  # une instance précise
.\install-node-red.ps1 -Uninstall -All -InstallRoot "..\Edge"                     # toutes
.\install-node-red.ps1 -Uninstall -InstallRoot "..\Edge"                          # liste + choix interactif
```

Le script désinstalle service (arrêt, `nssm remove`) puis dossier ; les droits administrateur ne sont requis que si un service est présent.

En mode silencieux (GPO/SCCM) : le commutateur `-UninstallExisting` désinstalle puis réinstalle la même instance ; sans lui, une instance existante est laissée en l'état et le script se termine sans erreur (idempotent).

### Paramètres du script

Lancé sans commutateur d'action, le script affiche un menu de choix (comme le script serveur) :

| Choix | Action |
|---|---|
| `[I]` | Installer une nouvelle instance (service Windows, admin requis) |
| `[F]` | Test local : fichiers seuls, depuis `.\Serveur` vers `.\Edge` (sans service, sans admin) |
| `[D]` | Désinstaller une ou des instances existantes |
| `[Q]` | Quitter (défaut si entrée vide) |

Les commutateurs court-circuitent le menu : usage scripté (GPO, SCCM).

```powershell
.\install-node-red.ps1                                          # menu interactif
.\install-node-red.ps1 -ShareFolder "\\srv\partage\node-red"    # partage personnalisé (menu affiché)
.\install-node-red.ps1 -InstanceName instance2                  # installer une seconde instance
.\install-node-red.ps1 -UninstallExisting                       # GPO : réinstaller instance1 sans question
.\install-node-red.ps1 -ShareFolder "..\Serveur" -InstallRoot "..\Edge"   # test local (sans toucher à C:\ProgramData)
```

Le dossier racine d'installation est paramétrable via `-InstallRoot` (défaut production : `C:\ProgramData\Sonceboz Manufacturing`).

### Lancement manuel d'une instance

Pour démarrer une instance en console (avant-plan, arrêt par Ctrl+C), exécuter le script **livré dans le kernel** sur le PC edge : [start-node-red.ps1](start-node-red.ps1). Exécuté depuis son dossier, il retrouve automatiquement l'instance (dossier parent) et son service. Même ligne de commande que le service (`-u` absolu + options `-D` issues du `settings-overrides.txt`) ; avertit si le service de l'instance tourne déjà (conflit de port).

```powershell
cd "C:\ProgramData\Sonceboz Manufacturing\node-red-instance1\node-red-kernel"
.\start-node-red.ps1
# ou en désignant un autre kernel :
.\start-node-red.ps1 -KernelPath "..\..\node-red-instance2\node-red-kernel"
```

> **Pourquoi NSSM ?** Un service Windows doit répondre aux commandes SCM (démarré, arrêté). Une commande `node` lancée par `sc.exe` seule ne répond pas au SCM et le service est tué. NSSM sert de wrapper : il lance Node-RED en tant qu'application et gère le cycle de vie (démarrage auto, redémarrage sur crash, logs).

### Déploiement

Ce script peut être exécuté via :
- GPO (Group Policy Objects)
- SCCM (System Center Configuration Manager)
- Scripts de démarrage Windows
- Outils d'orchestration (Ansible, PowerShell Remoting)

**Note importante :** le compte d'exécution doit avoir les droits de lecture sur le partage serveur et d'écriture sur `C:\ProgramData\Sonceboz Manufacturing\`.

### Vérification de l'installation

Après exécution, vérifier que :
- le dossier de destination contient `node-red-kernel\` (avec `node/`, `data/`, `nssm.exe`), `7zip\` et `node-red-kernel.zip` ;
- le service Windows **Node-Red-instance1** (ou le nom d'instance installée) existe, est en démarrage automatique et **Running** ;
- l'éditeur Node-RED répond sur `http://localhost:1880` ;
- les logs (`node-red-out.log` / `node-red-err.log`) ne montrent pas d'erreur au démarrage.

### Vérifier le paramètre `-u` (dossier de travail Node-RED)

Deux contrôles complémentaires :

1. **Commande enregistrée dans le service** — le paramètre doit pointer vers le `data/` du kernel :

   ```powershell
   & nssm.exe dump $ServiceName
   # ou via le registre :
   Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$ServiceName\Parameters" |
       Select-Object Application, AppDirectory, AppParameters
   # AppParameters doit contenir : -u "C:\...\node-red-kernel\data"
   ```

2. **UserDir réellement utilisé par Node-RED** — au démarrage, le log affiche :

   ```
   [info] User directory : 'C:\...\node-red-instance1\node-red-kernel\data'
   ```

   Après le premier démarrage, `flows.json`, `settings.js` et `.config.nodes.json` doivent exister dans ce dossier `data/` — s'ils apparaissent ailleurs, le paramètre `-u` est incorrect.

## References

- [Node-RED Supported Node versions](https://nodered.org/docs/faq/node-versions)
- [NSSM — the Non-Sucking Service Manager](https://nssm.cc/)
- [7-Zip download](https://www.7-zip.org/download.html)
