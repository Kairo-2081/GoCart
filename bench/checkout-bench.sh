#!/usr/bin/env bash
# Stress test for the checkout procedure (process_checkout in schema.sql), on a throwaway
# PostgreSQL database that is deleted afterwards. Two tests:
#
#   race        CUSTOMERS customers all try to buy one product with only SCARCE in stock, CLIENTS
#               at a time. Exactly SCARCE orders must succeed and stock must end at 0, never below.
#   throughput  CLIENTS customers check out random products for DURATION seconds (pgbench):
#               checkouts per second and average latency.
#
#   ./bench/checkout-bench.sh
#   CLIENTS=32 DURATION=60 ./bench/checkout-bench.sh
#
# Needs PostgreSQL 14+ (initdb, pg_ctl, psql, pgbench on PATH or in /usr/lib/postgresql/*/bin).
# Run as a normal user, not root. Never point it at a real database: it creates its own.
set -euo pipefail
cd "$(dirname "$0")/.."

CUSTOMERS="${CUSTOMERS:-2000}"
SCARCE="${SCARCE:-500}"
CLIENTS="${CLIENTS:-16}"
DURATION="${DURATION:-30}"
PRODUCTS="${PRODUCTS:-200}"
PORT="${PORT:-55432}"

[ "$(id -u)" = 0 ] && { echo "Run this as a normal user: PostgreSQL refuses to start as root." >&2; exit 1; }
PGBIN="$(dirname "$(command -v initdb 2>/dev/null || ls /usr/lib/postgresql/*/bin/initdb 2>/dev/null | tail -1)")"
[ -x "$PGBIN/initdb" ] || { echo "PostgreSQL not found. Install it, e.g. sudo apt install postgresql" >&2; exit 1; }

DATA="$(mktemp -d)"
cleanup() { "$PGBIN/pg_ctl" -D "$DATA" -m immediate stop >/dev/null 2>&1 || true; rm -rf "$DATA"; }
trap cleanup EXIT
"$PGBIN/initdb" -D "$DATA" -U bench -A trust >/dev/null
"$PGBIN/pg_ctl" -D "$DATA" -o "-p $PORT -k $DATA -c max_connections=$((CLIENTS + 20))" -l "$DATA/log" -w start >/dev/null
export PGHOST="$DATA" PGPORT="$PORT" PGUSER=bench PGDATABASE=postgres PGOPTIONS="-c client_min_messages=warning"
Q() { "$PGBIN/psql" -qAtX -v ON_ERROR_STOP=1 "$@"; }

Q -f schema.sql >/dev/null
Q -v customers="$CUSTOMERS" -v products="$PRODUCTS" -v scarce="$SCARCE" -f bench/seed.sql
echo "PostgreSQL $("$PGBIN/postgres" --version | awk '{print $3}'), $(nproc) CPU threads"

echo "== Race: $CUSTOMERS customers, $SCARCE in stock, $CLIENTS at a time"
Q -c "INSERT INTO cart (id, customer_id, product_id, quantity) SELECT 'r' || g, 'c' || g, 'hot', 1 FROM generate_series(1, $CUSTOMERS) g;"
start=$(date +%s.%N)
seq 1 "$CUSTOMERS" | xargs -P "$CLIENTS" -I{} "$PGBIN/psql" -qAtX -c \
  "CALL process_checkout('race{}', 'race-t{}', 'c{}', 60, 'Dhaka', 'Dhaka', '')" 2>/dev/null || true
took=$(echo "$(date +%s.%N) - $start" | bc)
read -r ok stock negative < <(Q -F ' ' -c "SELECT (SELECT count(*) FROM orders WHERE id LIKE 'race%'), (SELECT stock FROM products WHERE id = 'hot'), (SELECT count(*) FROM products WHERE stock < 0)")
printf '  %s orders placed, %s refused, stock left %s, products below zero %s (%.1f s)\n' "$ok" "$((CUSTOMERS - ok))" "$stock" "$negative" "$took"
if [ "$ok" = "$SCARCE" ] && [ "$stock" = 0 ] && [ "$negative" = 0 ]; then echo "  PASS: no overselling"; else echo "  FAIL: overselling or lost orders"; exit 1; fi

echo "== Throughput: $CLIENTS customers checking out for ${DURATION}s"
Q -c "DELETE FROM cart;"
"$PGBIN/pgbench" -n -c "$CLIENTS" -j "$(nproc)" -T "$DURATION" -D products="$PRODUCTS" -f bench/checkout.pgbench 2>&1 \
  | grep -E "^(number of transactions actually processed|number of failed|latency average|tps)" | sed 's/^/  /'
echo "  orders in the database: $(Q -c "SELECT count(*) FROM orders WHERE id NOT LIKE 'race%'")"
