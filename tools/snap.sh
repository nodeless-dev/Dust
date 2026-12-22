#!/bin/zsh
set -eu
dir=$(mktemp -d /tmp/Dust-XXXXXX)
echo "$dir"
open -nW --env APP_SNAPSHOT="$dir" --env APP_SNAPSHOT_PAGES="${APP_SNAPSHOT_PAGES:-Analyse,Performances,Stockage,Désinstallation,Mises à jour,settings}" --stdout "$dir/log" --stderr "$dir/errors" ~/Applications/Dust.app --args "$@"
cat "$dir/log"
