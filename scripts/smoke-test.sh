#!/usr/bin/env bash
set -euo pipefail

image="${1:?Usage: bash scripts/smoke-test.sh IMAGE}"
container="$(
  docker run --detach --rm \
    --publish 127.0.0.1::8080 \
    --user 101:101 \
    --read-only \
    --tmpfs /tmp:rw,noexec,nosuid,size=32m,mode=1777 \
    --cap-drop ALL \
    --security-opt no-new-privileges \
    "$image"
)"

cleanup() {
  local status=$?
  if (( status != 0 )); then
    docker logs "$container" >&2 || true
  fi
  docker rm --force "$container" >/dev/null 2>&1 || true
}
trap cleanup EXIT

port="$(docker port "$container" 8080/tcp | awk -F: 'NR == 1 {print $NF}')"
if [[ ! "$port" =~ ^[0-9]+$ ]]; then
  echo "Could not determine the container's published port." >&2
  exit 1
fi

response="$(curl --fail --silent --show-error --retry 10 --retry-connrefused \
  --retry-all-errors --retry-delay 1 --max-time 10 "http://127.0.0.1:$port/healthz")"
if ! grep -Eq '"status":"(ok|degraded|down)"' <<< "$response"; then
  echo "The application did not return the expected health response." >&2
  exit 1
fi
echo "Image $image returned a valid health response."
