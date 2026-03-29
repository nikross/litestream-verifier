#!/usr/bin/env bash
# Writes Litestream config to stdout.
#
# REPLICAS — comma-separated pairs only:
#   /absolute/path/to.db:s3_replica_prefix
#
# Left: exact logical path used by litestream replicate on the primary (must start with /).
# Right: full S3 key prefix for that replica (e.g. db, logs, or backups/db — no leading slash).
#
set -euo pipefail

REPLICAS="${REPLICAS:?Set REPLICAS, e.g. /data/data.db:db,/data/auxiliary.db:logs}"

emit_db_block() {
  local db_path="$1"
  local replica_s3_path="$2"
  echo "  - path: ${db_path}"
  echo "    replicas:"
  echo "      - type: s3"
  echo '        bucket: "${S3_BUCKET}"'
  echo "        path: ${replica_s3_path}"
  echo '        endpoint: "${S3_ENDPOINT}"'
  echo '        region: "${S3_REGION}"'
}

echo 'access-key-id: ${S3_ACCESS_KEY_ID}'
echo 'secret-access-key: ${S3_SECRET_ACCESS_KEY}'
echo ""
echo "dbs:"

emitted=0
IFS=',' read -ra PARTS <<< "$REPLICAS"
for raw in "${PARTS[@]}"; do
  seg="$(echo -n "$raw" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  [[ -z "$seg" ]] && continue
  if [[ "$seg" != *:* ]]; then
    echo "REPLICAS: each entry must be /path/to.db:s3_prefix (missing ':' in: ${seg})" >&2
    exit 1
  fi
  lf="${seg%%:*}"
  sp="${seg#*:}"
  lf="$(echo -n "$lf" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  sp="$(echo -n "$sp" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  sp="${sp#/}"
  sp="${sp%/}"
  if [[ -z "$lf" || -z "$sp" ]]; then
    echo "REPLICAS: empty path or S3 prefix in: ${seg}" >&2
    exit 1
  fi
  if [[ "$lf" != /* ]]; then
    echo "REPLICAS: left side must be an absolute path starting with / (got: ${lf})" >&2
    exit 1
  fi
  emit_db_block "$lf" "$sp"
  emitted=$((emitted + 1))
done

if ((emitted == 0)); then
  echo "REPLICAS must contain at least one /path/to.db:s3_prefix pair" >&2
  exit 1
fi
