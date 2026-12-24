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
image=ghcr.io/aplaideau/aspi-arcade-server:latest
old="$(docker image inspect -f '{{.Id}}' "$image" 2>/dev/null || true)"
docker compose pull -q aspi || { log "téléchargement de l'image impossible"; exit 0; }
new="$(docker image inspect -f '{{.Id}}' "$image" 2>/dev/null || true)"
if [ "$old" != "$new" ] || [ "$before" != "$after" ] || [ -z "$(docker compose ps -q aspi)" ]; then
  docker compose up -d
  log "mise à jour installée (code ${after:0:7}, image ${new:7:12})"
fi
