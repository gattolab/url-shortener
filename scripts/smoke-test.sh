#!/usr/bin/env bash
set -euo pipefail

image="${1:?Usage: bash scripts/smoke-test.sh IMAGE}"
suffix="smoke-$$-$RANDOM"
network="$suffix"
db="$suffix-db"
container=""

cleanup() {
  local status=$?
  if (( status != 0 )) && [[ -n "$container" ]]; then
    docker logs "$container" >&2 || true
  fi
  docker rm --force "$container" "$db" >/dev/null 2>&1 || true
  docker network rm "$network" >/dev/null 2>&1 || true
}
trap cleanup EXIT

# The app connects to PostgreSQL on startup, so provide a throwaway database.
docker network create "$network" >/dev/null
docker run --detach --rm --name "$db" --network "$network" \
  --env POSTGRES_PASSWORD=smoke --env POSTGRES_DB=url-shortener \
  postgres:17-alpine >/dev/null

for _ in $(seq 1 30); do
  docker exec "$db" pg_isready -U postgres -d url-shortener >/dev/null 2>&1 && break
  sleep 1
done
docker exec "$db" pg_isready -U postgres -d url-shortener >/dev/null

container="$(
  docker run --detach \
    --network "$network" \
    --publish 127.0.0.1::8080 \
    --user 101:101 \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=32m,mode=1777 \
    --cap-drop ALL \
    --security-opt no-new-privileges \
    --env SERVER_PORT=:8080 \
    --env SERVER_CACHE_DEPLOYMENT_TYPE=0 \
    --env DATABASE_HOST="$db" \
    --env DATABASE_PORT=5432 \
    --env DATABASE_PASSWORD=smoke \
    "$image"
)"

port="$(docker port "$container" 8080/tcp | awk -F: 'NR == 1 {print $NF}')"
if [[ ! "$port" =~ ^[0-9]+$ ]]; then
  echo "Could not determine the container's published port." >&2
  exit 1
fi

response="$(curl --fail --silent --show-error --retry 10 --retry-connrefused \
  --retry-all-errors --retry-delay 1 --max-time 10 "http://127.0.0.1:$port/healthz")"
if ! grep -Eq '"status":"ok"' <<< "$response"; then
  echo "The application did not return the expected health response." >&2
  exit 1
fi
echo "Image $image returned a valid health response."
