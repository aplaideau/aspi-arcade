#!/bin/bash
# Installation d'Aspi Arcade sur la VM, une seule fois : bash ~/aspi-arcade/deploy/installer.sh
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
mkdir -p data && sudo chown 1000:1000 data
sudo docker compose pull -q && sudo docker compose up -d
sudo cp aspi-auto-update.service aspi-auto-update.timer /etc/systemd/system/
sudo sed -i "s#/home/opc/aspi-arcade#$(dirname "$PWD")#" /etc/systemd/system/aspi-auto-update.service
sudo systemctl daemon-reload && sudo systemctl enable --now aspi-auto-update.timer
sudo tailscale funnel --bg --https=10000 http://127.0.0.1:8090
sleep 3
echo; echo "Vérification :"; curl -fsS http://127.0.0.1:8090/v1/health && echo
echo; echo "Adresse à donner à l'appli (ligne https://… :10000) :"
sudo tailscale funnel status | grep -E "https://.*:10000" || sudo tailscale funnel status
