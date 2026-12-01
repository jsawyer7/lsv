#!/usr/bin/env bash
# Live simulation: real Puma server + real HTTP + concurrent bots, against a THROWAWAY database.
#   script/simulation/run.sh            (uses port 3999; override with SIM_PORT)
# Nothing touches your development or test data: the database literal_verification_sim is created and dropped.
set -u
cd "$(dirname "$0")/../.."
PORT="${SIM_PORT:-3999}"
DB=literal_verification_sim
export RAILS_ENV=test DATABASE_URL="postgresql:///$DB" SIM_DIR="$(mktemp -d)"
export RAILS_MAX_THREADS=10
SERVER_PID=""
cleanup() {
  [ -n "$SERVER_PID" ] && kill "$SERVER_PID" 2>/dev/null && wait "$SERVER_PID" 2>/dev/null
  dropdb --if-exists "$DB" >/dev/null 2>&1
  rm -rf "$SIM_DIR" tmp/pids/sim.pid
}
trap cleanup EXIT

echo "== preparing throwaway database $DB"
dropdb --if-exists "$DB" >/dev/null 2>&1
bin/rails db:create db:schema:load >/dev/null 2>&1 || { echo "could not create the simulation database"; exit 2; }
bin/rails runner 'require Rails.root.join("lib/append_only_table"); AppendOnlyTable.install_all!' >/dev/null 2>&1
bin/rails runner script/simulation/seed.rb 2>&1 | grep -v DEPRECATION || exit 2

echo "== starting the server on port $PORT (test environment, simulation database)"
bin/rails server -p "$PORT" -P tmp/pids/sim.pid >"$SIM_DIR/server.log" 2>&1 &
SERVER_PID=$!
for _ in $(seq 1 60); do curl -s -o /dev/null "http://127.0.0.1:$PORT/mcp" 2>/dev/null && break; sleep 1; done

echo "== the bots go to work (real HTTP, concurrent)"
ruby script/simulation/drive.rb "http://127.0.0.1:$PORT" "$SIM_DIR"; DRIVE=$?

echo
echo "== checking what is in the database"
bin/rails runner script/simulation/verify.rb 2>&1 | grep -v DEPRECATION; VERIFY=${PIPESTATUS[0]}

echo
if grep -qiE "error|exception" "$SIM_DIR/server.log"; then echo "server log mentions errors:"; grep -iE "error|exception" "$SIM_DIR/server.log" | head -5; fi
[ "$DRIVE" -eq 0 ] && [ "$VERIFY" -eq 0 ] && { echo "SIMULATION PASSED"; exit 0; } || { echo "SIMULATION FAILED"; exit 1; }
