#!/bin/bash
# Mise à jour automatique d'Aspi Arcade : configuration depuis GitHub et nouvelle image publiée.
# Lancé toutes les 5 minutes par aspi-auto-update.timer.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
mkdir -p data && chown 1000:1000 data 2>/dev/null || true
LOG=data/auto-update.log
log() { echo "$(date -Is) $*" >> "$LOG"; tail -n 200 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"; }
OWNER="$(stat -c %U ..)"
as_owner() { if [ "$(id -u)" = 0 ] && [ "$OWNER" != root ]; then runuser -u "$OWNER" -- "$@"; else "$@"; fi; }
before="$(as_owner git rev-parse HEAD)"
as_owner git fetch -q origin main && as_owner git merge -q --ff-only origin/main || log "git : mise à jour impossible"
after="$(as_owner git rev-parse HEAD)"
# Nouveau code (ou conteneur arrêté) : on reconstruit et on relance
if [ "$before" != "$after" ] || [ -z "$(docker compose ps -q aspi)" ]; then
  if docker compose up -d --build; then log "mise à jour installée (code ${after:0:7})"; else log "construction impossible"; fi
fi
