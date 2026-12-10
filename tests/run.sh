#!/usr/bin/env bash
# Corre las pruebas de la página y de la base local.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

node --test tests/pure.test.mjs
python3 -m unittest tests.test_deseos.ParserTests

if ! command -v pg_lsclusters >/dev/null 2>&1; then
  echo "Falta PostgreSQL para las pruebas del sorteo." >&2
  exit 1
fi

ver="$(pg_lsclusters --no-header | awk 'NR==1 {print $1}')"
name="$(pg_lsclusters --no-header | awk 'NR==1 {print $2}')"
sudo pg_ctlcluster "$ver" "$name" start || true

sudo -u postgres psql -v ON_ERROR_STOP=1 -d postgres -c \
  "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = 'intercambio_test' AND pid <> pg_backend_pid();" \
  >/dev/null || true
sudo -u postgres psql -v ON_ERROR_STOP=1 -d postgres -c "DROP DATABASE IF EXISTS intercambio_test;"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d postgres -c "CREATE DATABASE intercambio_test;"

tmp="$(mktemp)"
sed 's/CAMBIA-ESTE-CODIGO/clave-de-prueba/g' \
  supabase/migrations/20261210120000_init.sql > "$tmp"
chmod a+r "$tmp"
sudo -u postgres psql -d intercambio_test -v ON_ERROR_STOP=1 -f "$tmp"
rm -f "$tmp"

sec="$(mktemp)"
cp "$root/tests/security.sql" "$sec"
chmod a+r "$sec"
sudo -u postgres psql -d intercambio_test -v ON_ERROR_STOP=1 -f "$sec"
rm -f "$sec"
echo "SQL OK"
