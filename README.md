# Dust

Dust est un utilitaire natif pour analyser, entretenir et surveiller son Mac.

[Télécharger Dust](https://github.com/nodeless-dev/Dust/releases/latest)

Nécessite macOS 26 ou ultérieur. Compatible avec les Mac Apple Silicon et Intel.

## Fonctionnalités

- Analyser les fichiers et libérer de l’espace après confirmation.
- Surveiller le processeur, la mémoire, la batterie et les processus.
- Explorer l’occupation du stockage par dossier.
- Désinstaller les applications tierces et examiner leurs fichiers associés.
- Gérer les mises à jour des paquets Homebrew.
- Installer les nouvelles versions de Dust directement depuis l’application.

## Installation

Téléchargez et décompressez l’archive ZIP, puis déplacez Dust dans Applications. La distribution utilise une signature locale et n’est pas notarisée par Apple. macOS peut demander une autorisation à la première ouverture.

Les mises à jour suivantes sont accessibles depuis le menu **Dust → Rechercher les mises à jour…** et les réglages. Elles sont vérifiées cryptographiquement par Sparkle.

Les suppressions de fichiers sont définitives après confirmation. Vérifiez la sélection avant de procéder.

## Compilation

Xcode 26 ou ultérieur est requis.

```sh
./build.sh --open
tools/selftest.sh
```

Pour produire une archive universelle, utilisez `./build.sh --zip`. La publication des mises à jour nécessite la clé de signature Sparkle conservée dans le trousseau du mainteneur. `tools/appcast.sh` génère le flux signé destiné à la release GitHub.
