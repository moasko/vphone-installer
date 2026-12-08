<p align="center"><img src="installer/assets/logo-256.png" width="64" alt="logo vphone Installer"></p>

<h1 align="center">vphone Installer</h1>

<p align="center"><b>Un iPhone virtuel (iOS 27) sur Windows, installé depuis une seule fenêtre, sans taper de commande.</b></p>

<p align="center"><img src="docs/screenshots/welcome.png" width="760" alt="Page d'accueil : vérification du PC"></p>

[vphone-windows](https://github.com/atomsprout/vphone-windows) fait tourner un iPhone virtuel dans une fenêtre Windows. Mais avant de l'utiliser, il faut fabriquer soi-même le « dossier téléphone » à partir du firmware publié par Apple. Pour ça, le guide officiel demande d'installer WSL2, de taper des commandes Linux, d'attendre plusieurs heures puis de copier des fichiers à la main.

**vphone-installer fait tout ça à votre place**, avec un assistant graphique :

1. **Vérification du PC** : Windows, mémoire, processeur, virtualisation, carte graphique (Vulkan + `VK_EXT_external_memory_host`) et espace disque.
2. **Installation de WSL2** si besoin. Windows demande une fois les droits administrateur, puis l'assistant se relance tout seul après le redémarrage.
3. **Distribution Ubuntu dédiée** (`vphone-builder`), installée sur le disque que vous choisissez. Vos propres distributions WSL ne sont pas touchées.
4. **Construction du dossier téléphone** avec [vphone-linux](https://github.com/YahiaAngelo/vphone-linux), dans une version figée, plus les correctifs nécessaires pour WSL. Une barre de progression montre l'avancement.
5. **Copie vers Windows**, installation de vphone-windows, puis un bouton **« Lancer l'iPhone »**.

Vous pouvez fermer la fenêtre à tout moment : la construction continue en arrière-plan, et l'assistant reprend où il en était quand vous le rouvrez.

> iOS n'est **pas** inclus et ne le sera jamais. Il est téléchargé directement chez Apple, sur votre PC.

## Utilisation

1. Téléchargez **`vphone-installer-<version>.zip`** depuis la [page des releases](https://github.com/moasko/vphone-installer/releases), puis décompressez-le.
2. Double-cliquez sur **`Install-VPhone.cmd`**.
3. Choisissez un dossier d'installation sur un disque qui a **au moins 100 Go libres** (beaucoup moins si une partie est déjà là).
4. Regardez la liste **« Déjà présent sur ce PC »** : l'assistant cherche tout seul ce qui existe déjà et le réutilise, le reste est fait depuis zéro.
   - un iPhone déjà construit (dossier téléphone), ou commencé dans WSL : la construction reprend là où elle s'était arrêtée ;
   - les outils vphone-linux déjà compilés dans une distribution WSL (1 à 2 h gagnées) ;
   - une distribution Ubuntu existante, ou l'image `ubuntu-26.04*.tar*` déjà téléchargée ;
   - `iPhone17,3_27.0.1_24A446_Restore.ipsw` et `cloudOS*.ipsw` (Téléchargements, Bureau, Documents, dossiers aux noms parlants sur chaque disque) ;
   - vphone-windows déjà installé.

   Si les firmwares sont ailleurs, indiquez leur dossier dans « Firmwares déjà téléchargés ».
5. Cliquez sur **Installer**.

## Aperçu

| Construction en cours | Terminé |
|---|---|
| ![progression](docs/screenshots/progress.png) | ![terminé](docs/screenshots/done.png) |

## Configuration requise

| | Minimum | Remarque |
|---|---|---|
| Windows | 10 (2004+) ou 11, 64 bits | |
| Mémoire | 16 Go | La VM utilise 8 Go |
| Disque | ~100 Go libres | Distribution WSL + firmware + disque de l'iPhone |
| Processeur | Virtualisation activée (VT-x / AMD-V) | Plus il a de threads, plus c'est rapide |
| Carte graphique | Vulkan avec `VK_EXT_external_memory_host` | Testé sur NVIDIA uniquement par vphone-windows |

## Durée

| Étape | Durée typique |
|---|---|
| Outils (paquets, Rust, Swift, QEMU, noyau WSL) | 1 à 2 h, une seule fois |
| Téléchargement d'iOS chez Apple (13,5 Go) | selon votre connexion |
| Pilote graphique, patch, restauration | 1 à 2 h |
| Premier démarrage (migration des données iOS) | 30 min à plus de 2 h |

Sur un processeur récent (16 threads), prévoyez une demi-journée. Sur un portable ancien, plutôt une journée.

## En cas de problème

- Le bouton **« Ouvrir les journaux »** ouvre `logs\` dans le dossier d'installation. `build.log` contient toute la construction.
- **« Réessayer »** reprend à la dernière étape réussie : rien n'est refait inutilement.
- Pour supprimer la distribution de build après coup : `wsl --unregister vphone-builder`. Ça libère environ 60 Go, et le dossier téléphone copié dans `vm\` reste utilisable.

## Comment ça marche

Voir [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) : les étapes, le protocole de progression, et les correctifs appliqués à vphone-linux (chacun est proposé en amont).

## Crédits

- [vphone-linux](https://github.com/YahiaAngelo/vphone-linux) (MIT) : la construction du dossier téléphone.
- [vphone-windows](https://github.com/atomsprout/vphone-windows) (MIT, QEMU sous GPL) : l'émulateur Windows.
- [vphone-cli](https://github.com/Lakr233/vphone-cli) : les outils firmware.

Ce projet n'a aucun lien avec Apple. iOS est une marque d'Apple Inc.

Licence : MIT.
