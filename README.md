# Dust

Utilitaire natif pour macOS 26 ou ultérieur. SwiftUI, AppKit, Charts, Mach et IOKit. Aucune bibliothèque externe.

- Analyse à la demande. Les téléchargements et la Corbeille sont facultatifs. Les résidus possibles sont des caches sans application identifiée.
- Performances du Mac, historique court, pression mémoire, autonomie et capacité estimée selon le matériel. Le regroupement des processus est approximatif pour les services partagés.
- Stockage par dossier en lecture seule. Les tailles sur disque ne garantissent pas le gain réel sur APFS.
- Désinstallation des apps tierces accessibles dans les deux dossiers Applications. Les données personnelles associées et les agents sont protégés. La réinitialisation est partielle.
- Mises à jour via Homebrew installé dans /opt/homebrew ou /usr/local. La recherche utilise brew outdated. Actualiser Homebrew lance brew update. Les mises à niveau sélectionnées peuvent entraîner des changements de dépendances.

**La suppression est définitive après confirmation.** Vérifiez chaque chemin et sauvegardez vos données. Les opérations sur plusieurs fichiers ne sont pas atomiques. Les autorisations macOS peuvent limiter les résultats.

## Compilation

Avec Xcode 26 ou supérieur, lancer `./build.sh --zip` pour installer Dust dans ~/Applications et produire le ZIP universel dans dist. La signature par défaut est locale, sans notarisation. Exécuter `tools/selftest.sh` pour les tests. Pour les captures, lancer `./build.sh --debug` puis `tools/snap.sh`.
