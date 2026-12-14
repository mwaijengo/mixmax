#!/bin/sh
set -eu
echo "[start] pwd=$(pwd) PORT=${PORT:-unset} NODE_ENV=${NODE_ENV:-unset} DB_PATH=${DB_PATH:-unset}"
echo "[start] listing /app:"
ls -la /app || true
echo "[start] listing /app/src:"
ls -la /app/src || true
echo "[start] listing /data:"
ls -la /data || true
exec node src/server.js
