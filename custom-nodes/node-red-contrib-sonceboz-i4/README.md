# node-red-contrib-sonceboz-i4

Nodes personnalisées « Sonceboz » pour Node-RED, regroupées dans ce package et copiées directement dans `node-red-kernel/data/node_modules/` par le script serveur (chargées par Node-RED sans passage par npm).

Documentation générale du déploiement : [readme.md](../../readme.md) du dépôt.

## Charte graphique

Charte graphique commune à toutes ces nodes, appliquée dans l'éditeur :

| Élément                       | Valeur                            |
|-------------------------------|-----------------------------------|
| Couleur de fond de la node    | Rouge `rgb(226,0,26)`             |
| Couleur du texte              | Blanc                             |
| Catégorie de la palette       | `Sonceboz` (regroupement dédié)   |
| Icône                         | Logo Sonceboz tout blanc — fichier unique `nodes/icons/sonceboz.svg`, partagé par toutes les nodes du package (Node-RED scanne le dossier `icons/` du dossier contenant les fichiers de nodes) |

## Node `global-export`

À chaque message reçu sur son entrée, exporte l'intégralité du contexte global dans `global-back.json`, à la racine du dossier de travail Node-RED (`node-red-kernel/data/`), au format JSON compact. Le message d'entrée est réémis en sortie.

Fiabilité de l'export (aucune donnée corrompue en cas d'incident) :

- **Écriture atomique** : écriture dans un fichier temporaire (`*.tmp`) + `fsync`, puis `rename` par-dessus la cible — jamais d'écriture directe dans `global-back.json` ;
- **Vérification avant remplacement** : le temporaire est relu et validé (identique au contenu écrit, JSON parseable) avant le `rename` ; en cas d'échec, il est supprimé et l'ancien fichier reste intact ;
- **Sérialisation protégée** : valeurs cycliques, `BigInt`, fonctions, `RegExp` et `Buffer` sont converties (marqueurs `[Circular]`, `[Function]`…) au lieu de faire échouer l'export.

Le fichier produit contient les clés du contexte global sous `data`, avec un en-tête `exportedAt` / `keyCount` / `exporterVersion` :

```json
{"exportedAt":"...","exporterVersion":"0.1.0","keyCount":2,"data":{"cle1":...,"cle2":...}}
```

## Node `global-import`

À chaque message reçu sur son entrée, remplace **totalement** le contexte global par le contenu de `global-back.json` (même fichier que `global-export`, à la racine du dossier de travail Node-RED). Le message d'entrée est réémis en sortie ; seules les clés du fichier subsistent dans le contexte (les clés absentes du fichier sont supprimées).

Chaîne de vérification (aucune donnée corrompue en cas d'incident) :

1. **Validation complète avant toute modification** : lecture du fichier, `JSON.parse`, contrôle strict du format produit par `global-export` (en-têtes `exporterVersion`, `exportedAt`, `keyCount` + section `data`, cohérence `keyCount` / nombre réel de clés). Tout écart → erreur, **contexte intact** ;
2. **Pose avant suppression** : toutes les valeurs du fichier sont d'abord écrites dans le contexte ; les clés actuelles absentes du fichier ne sont supprimées qu'ensuite — un échec en cours de pose laisse les données précédentes relisibles, un nouvel import complète l'opération ;
3. **Vérification finale par relecture** : chaque clé est relue depuis le contexte et comparée à la valeur du fichier, et il est vérifié qu'aucune clé superflue ne subsiste. Tout écart → erreur (statut rouge de la node + message sur la sortie debug).

Erreur si le fichier est absent, corrompu, ou non produit par `global-export` (JSON brut refusé) : le contexte n'est jamais modifié.

## Node `manager`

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
