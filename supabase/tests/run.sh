#!/bin/bash
# Testa o banco num Postgres local: ./supabase/tests/run.sh
set -e; cd "$(dirname "$0")/.."
P="sudo -u postgres psql -v ON_ERROR_STOP=1 -q"
$P -c 'drop database if exists crm_test' -c 'create database crm_test'
for f in tests/shim.sql migrations/00[1-5789]*.sql migrations/01*.sql migrations/02*.sql tests/permissoes.sql; do cat "$f" | $P -d crm_test || { echo "FALHOU em $f"; exit 1; }; done
