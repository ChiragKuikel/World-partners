#!/usr/bin/env bash
set -euo pipefail

APP_DIR=/opt/apps/world-partners

echo "==> Loading Docker image"
docker load < "$APP_DIR/app.tar.gz"

echo "==> Starting services"
cd "$APP_DIR"
docker compose -p world-partners up -d --remove-orphans

echo "==> Pruning dangling images"
docker image prune -f

echo "==> Deploy complete"
