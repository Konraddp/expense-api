#!/bin/bash
# Läuft AUF DEM SERVER, ausgelöst von GitHub Actions über AWS SSM Run Command.
# Aufruf: bash deploy.sh <image-tag> <erwartete-version>
set -euo pipefail

TAG="$1"
EXPECTED_VERSION="$2"
cd /opt/expense-api

compose() {
  docker compose --env-file .env --env-file release.env "$@"
}

# Aktuellen Stand merken, damit wir im Fehlerfall zurückrollen können.
if [ -f release.env ]; then
  cp release.env release.previous.env
fi
echo "IMAGE_TAG=$TAG" > release.env

echo "==> Pull $TAG"
compose pull api db

echo "==> Start und warten, bis alle Container healthy sind"
if ! compose up -d --wait --wait-timeout 120; then
  echo "!!! Neue Version wurde nicht healthy. Logs:"
  compose logs --tail 50 api || true
  if [ -f release.previous.env ]; then
    echo "==> Rollback auf $(cat release.previous.env)"
    cp release.previous.env release.env
    compose up -d --wait --wait-timeout 120 || true
  fi
  exit 1
fi

echo "==> Version prüfen"
version=$(curl -fsS http://127.0.0.1/health | python3 -c 'import json, sys; print(json.load(sys.stdin)["version"])')
if [ "$version" != "$EXPECTED_VERSION" ]; then
  echo "!!! Erwartet $EXPECTED_VERSION, läuft aber $version"
  exit 1
fi

# Alte, nicht mehr referenzierte Image-Schichten aufräumen (Platte ist nur 10 GB groß).
docker image prune -f >/dev/null

echo "==> Deployed $TAG"
compose ps
