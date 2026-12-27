#!/bin/sh
set -eu

CLAMD_HOST="${CLAMD_HOST:-127.0.0.1}"
CLAMD_PORT="${CLAMD_PORT:-3310}"
CLAMD_WAIT_SECONDS="${CLAMD_WAIT_SECONDS:-60}"
FRESHCLAM_INTERVAL_SECONDS="${FRESHCLAM_INTERVAL_SECONDS:-21600}"

# Keep clamd signature DB populated (non-fatal on transient mirror outages)
if [ ! -f /var/lib/clamav/main.cvd ] && [ ! -f /var/lib/clamav/main.cld ]; then
  echo "[clamav] Signature DB missing; running initial freshclam..."
  freshclam || echo "[clamav] Initial freshclam warning (continuing so scanner fails closed safely)"
else
  echo "[clamav] Existing signature DB found; refreshing in background..."
  (freshclam || true) &
fi

# Start clamd bound strictly to internal loopback inside container
clamd -c /etc/clamav/clamd.conf &

# Wait for clamd TCP readiness instead of a fixed sleep
elapsed=0
while [ "$elapsed" -lt "$CLAMD_WAIT_SECONDS" ]; do
  if node -e "const n=require('net');const s=n.createConnection({host:'${CLAMD_HOST}',port:${CLAMD_PORT}});s.setTimeout(1000);s.on('connect',()=>{s.write('zPING\\0');});s.on('data',(d)=>{if(d.toString().includes('PONG')){s.destroy();process.exit(0);}});s.on('error',()=>process.exit(1));s.on('timeout',()=>{s.destroy();process.exit(1);});" 2>/dev/null; then
    echo "[clamav] clamd ready on ${CLAMD_HOST}:${CLAMD_PORT} after ${elapsed}s"
    break
  fi
  sleep 1
  elapsed=$((elapsed + 1))
done

if [ "$elapsed" -ge "$CLAMD_WAIT_SECONDS" ]; then
  echo "[clamav] Warning: clamd did not respond within ${CLAMD_WAIT_SECONDS}s; server will return 503 fail-closed until ready."
fi

# Periodic background signature refresh loop
(
  while true; do
    sleep "$FRESHCLAM_INTERVAL_SECONDS"
    echo "[clamav] Running scheduled freshclam refresh..."
    freshclam || true
  done
) &

exec node /app/server.mjs
