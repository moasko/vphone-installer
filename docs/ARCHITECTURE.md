# Architecture

```
Install-VPhone.cmd
└─ installer/VPhoneInstaller.ps1      Interface WPF au style macOS (PowerShell 5.1, inclus dans Windows)
   ├─ installer/lib/Core.ps1          logique sans interface : état, vérifications, étapes, lecture du journal
   ├─ installer/assets/logo.xaml      logo vectoriel (tools/Export-Logo.ps1 → PNG + ICO)
   ├─ inventaire (« Déjà présent »)   voir « Réutilisation » plus bas
   ├─ vérifications                   RAM, CPU, virtualisation, Vulkan (sonde C# via vulkan-1.dll), disque
   ├─ wsl --install --no-distribution (élevé, une fois) + RunOnce pour reprendre après redémarrage
   ├─ wsl --import <image locale>, sinon wsl --install -d Ubuntu-26.04 --name vphone-builder --location <dossier>\wsl
   ├─ backend/prepare-distro.sh       (root) utilisateur vphone, sudo sans mot de passe, systemd
   ├─ backend/vphone-build.sh         (vphone) le build complet, journal dans <dossier>\logs\build.log
   │   ├─ clone vphone-linux @ tag figé (VPHONE_LINUX_REF), ou checkout existant gardé tel quel
   │   ├─ backend/fixes.sh            correctifs WSL
   │   ├─ setup/setup.sh -y           dépendances + compilation, sauté si les outils sont déjà compilés
   │   ├─ copie des .ipsw déjà présents dans le cache
   │   ├─ setup/create-vm.sh          jusqu'à 3 essais, chacun reprend à la dernière étape réussie
   │   ├─ arrêt de la VM
   │   └─ copie vers <dossier>\vm\ios27 (sans les arbres de restauration)
   ├─ installer/Install-VphoneWindows.ps1  dernière release GitHub, installateur NSIS en /S
   └─ %APPDATA%\vphone-windows\vm-folder.txt  → vphone-windows démarre directement sur ce dossier
```

## Réutilisation de l'existant

Avant d'installer, l'assistant fait l'inventaire (fonction `Get-Plan` de `Core.ps1`) et réutilise ce
qu'il trouve ; le reste est fait depuis zéro.

| Élément | Où il est cherché | Effet |
|---|---|---|
| Dossier téléphone | `%APPDATA%\vphone-windows\vm-folder.txt`, `<dossier>\vm\*` (Disk.img, nvram.bin, ecid, config.plist, SEPStorage) | aucune construction |
| Travail dans WSL | `backend/probe.sh detect` lancé dans chaque distribution, en parallèle | la meilleure est reprise : iPhone fini > commencé (`.create-state`) > outils compilés > sources |
| Outils vphone-linux | QEMU, vphone-cli Release, `apfs.ko` dont le vermagic = `uname -r` | `setup.sh` sauté, checkout gardé |
| Ubuntu | distributions WSL, puis `ubuntu*26.04*.tar*` / `.wsl` sur le disque | `wsl --import` au lieu du téléchargement |
| Firmwares | dossier choisi, puis recherche bornée (12 s, profondeur 4, dossiers aux noms parlants d'abord) | copiés dans le cache au lieu d'être téléchargés |
| vphone-windows | dossier par défaut, clé de désinstallation, raccourci du menu Démarrer | pas réinstallé |

Dans une distribution qui appartient à l'utilisateur, l'assistant ne change rien sans demander :
si `sudo` y demande un mot de passe, il propose d'ajouter `/etc/sudoers.d/vphone-installer`.
Si un `setup.sh` ou un `create-vm.sh` lancé à la main tourne déjà, le build attend qu'il finisse.

## Pourquoi une distribution dédiée

`setup.sh` et `create-vm.sh` appellent `sudo` des dizaines de fois (apt, insmod, usbmuxd, USB/IP,
`fw patch`, `cfw install`). Sans terminal, il faut un `sudo` sans mot de passe. Le configurer dans
la distribution personnelle de l'utilisateur serait intrusif : `vphone-builder` est jetable.
L'installer avec `--location` permet aussi de mettre le VHDX (environ 60 Go) sur le disque choisi
plutôt que sur `C:`.

## Protocole de progression

`vphone-build.sh` écrit toute sa sortie dans `build.log`, plus des lignes réservées à l'interface :

| Ligne | Sens |
|---|---|
| `@@STAGE <clé>` | une étape du script commence (`sources`, `fixes`, `setup`, `firmware`, `create`, `stop`, `copy`) |
| `@@DONE <dossier>` | terminé |
| `@@FAILED <message>` | arrêté ; relancer reprend |

L'assistant lit aussi les repères des scripts amont (`▶ restore`, `• cfw (already done)`,
`Building QEMU`…) et les convertit en pourcentage (table `$Milestones`). Le journal est lu par
morceaux (seulement les nouveaux octets), donc même un `build.log` énorme reste léger à suivre.

## Reprise

Chaque niveau est rejouable :
- l'assistant enregistre son état dans `%LOCALAPPDATA%\vphone-installer\state.json` ;
- `vphone-build.sh` saute ce qui est déjà fait et prend un verrou (`flock`) pour qu'il n'y ait
  jamais deux builds en même temps ;
- `create-vm.sh` garde un fichier d'état par VM (`.create-state`).

Si l'assistant est rouvert pendant un build, il **suit** le build en cours au lieu d'en lancer un
second (`pgrep`).

## Correctifs apportés à vphone-linux (`backend/fixes.sh`)

Tous ont été constatés pendant une installation réelle sous WSL2 (noyau 6.18.58.1, Ubuntu 26.04).

1. **linux-apfs-rw compilé avec les mauvais en-têtes.** `setup.sh` ne compile contre l'arbre du
   noyau Microsoft que si `/lib/modules/$(uname -r)/build` n'existe pas. Sous WSL, ce chemin peut
   exister sans être le bon, et le module ne se charge alors pas (l'étape `fw patch` d'iOS 27
   échoue). Correctif : sous WSL, toujours utiliser l'arbre Microsoft.
2. **Arbre du noyau WSL à moitié compilé.** Si la première compilation est interrompue,
   `net/wireless/shipped-certs.c` reste tronqué et toutes les compilations suivantes échouent.
   Correctif : supprimer le fichier généré et terminer la compilation avec les mêmes options que
   `tools/wsl-kernel-tree.sh`, puis relancer `setup.sh`.

Chaque correctif vérifie que le code amont est bien celui qu'il attend. Si l'amont change, il
s'arrête avec un message clair au lieu de deviner. Ils sont destinés à être proposés en pull
request à vphone-linux, puis retirés d'ici une fois fusionnés.

## Ce qui n'est pas automatisable

- **Les heures de calcul** : tout le CPU ARM est émulé (TCG). L'assistant enlève les commandes,
  pas l'attente.
- **Le redémarrage** après l'activation de WSL2, sur un PC qui ne l'a jamais eu.
- **La virtualisation dans le BIOS**, si elle est désactivée : l'assistant le détecte et
  l'explique.
- **Fournir iOS** : seul le PC de l'utilisateur le télécharge chez Apple. Aucune image n'est
  redistribuée.

## Développement

- `VPhoneInstaller.ps1 -SelfTest` : affiche l'inventaire et les vérifications dans la console.
- `VPhoneInstaller.ps1 -Screenshot docs\screenshots` : génère les captures du README avec des données
  de démonstration (rien n'est installé).
- `tools\Export-Logo.ps1` : régénère `logo-256.png`, `logo-512.png` et `vphone-installer.ico`.

## Idées pour la suite

- Empaqueter l'assistant en `.exe` signé (ps2exe ou une petite appli C#) et le publier en release.
- Un choix de version d'iOS (lu depuis `setup/data/compatibility.json`).
- Proposer d'ajuster `.wslconfig` (mémoire) sur les PC qui ont 16 Go.
- Désinstallation en un clic (`wsl --unregister vphone-builder`, dossier `vm\`).
