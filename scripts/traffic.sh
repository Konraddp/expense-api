#!/bin/bash
# Erzeugt gemischten Testverkehr, damit im Dashboard etwas zu sehen ist.
# Aufruf: ./scripts/traffic.sh [URL] [Sekunden]
set -u
URL="${1:-http://127.0.0.1:8000}"
DURATION="${2:-120}"
end=$((SECONDS + DURATION))
categories=(kaffee bahn lebensmittel kino)

echo "Sende Traffic an $URL für $DURATION Sekunden (Ctrl+C zum Abbrechen) ..."
while [ $SECONDS -lt $end ]; do
  cat=${categories[$((RANDOM % 4))]}
  amount="$((RANDOM % 50 + 1)).$((RANDOM % 90 + 10))"
  curl -s -o /dev/null -X POST "$URL/expenses" -H 'Content-Type: application/json' \
    -d "{\"amount\":\"$amount\",\"category\":\"$cat\",\"spent_on\":\"2026-12-05\"}"
  curl -s -o /dev/null "$URL/expenses?month=2026-12"
  curl -s -o /dev/null "$URL/expenses/summary?month=2026-12"
  curl -s -o /dev/null "$URL/expenses/$((RANDOM % 500))"         # oft 404
  curl -s -o /dev/null "$URL/expenses?month=kaputt"               # 422
  sleep 0.2
done
echo "Fertig."
