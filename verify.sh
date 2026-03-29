#!/usr/bin/env bash
# Restores and checks each DB listed in LITESTREAM_CONFIG. That file is generated
# from REPLICAS (see generate-litestream-config.sh).
set -euo pipefail

LITESTREAM_CONFIG="${LITESTREAM_CONFIG:?Set LITESTREAM_CONFIG to your litestream.yml path}"

log() {
  printf '%s %s\n' "$(date -u +"%Y-%m-%dT%H:%M:%SZ")" "$*"
}

cleanup_files=()
cleanup() {
  ((${#cleanup_files[@]})) && rm -f "${cleanup_files[@]}"
}
trap cleanup EXIT

mapfile -t db_paths < <(yq eval -r '.dbs[] | .path' "$LITESTREAM_CONFIG")
if ((${#db_paths[@]} == 0)); then
  log "No database paths in ${LITESTREAM_CONFIG} (check REPLICAS and config generation)"
  exit 1
fi

log "Verifying ${#db_paths[@]} database(s) from config"

logs_stale=0

for db_path in "${db_paths[@]}"; do
  [[ -z "$db_path" ]] && continue
  slug="${db_path#/}"
  slug="${slug//\//-}"
  tmp_db="/tmp/litestream-verify-${slug}"
  cleanup_files+=("$tmp_db")

  log "Restore: ${db_path} -> ${tmp_db}"
  set +e
  litestream restore -config "$LITESTREAM_CONFIG" -o "$tmp_db" "$db_path"
  _rc=$?
  set -e
  if [[ $_rc -ne 0 ]]; then
    log "litestream restore failed (exit ${_rc}) for ${db_path}"
    exit 1
  fi

  log "PRAGMA integrity_check: ${db_path}"
  result="$(sqlite3 "$tmp_db" "PRAGMA integrity_check;")"
  if [[ "$result" != "ok" ]]; then
    log "Integrity check failed for ${db_path}: ${result}"
    exit 1
  fi
  log "OK: ${db_path}"

  if [[ "$(basename "$db_path")" == "auxiliary.db" ]]; then
    latest="$(sqlite3 "$tmp_db" "SELECT created FROM _logs ORDER BY created DESC LIMIT 1;" 2>/dev/null || true)"
    if [[ -z "$latest" ]]; then
      log "auxiliary.db: no row in _logs (cannot read latest created)"
      exit 1
    fi
    age_sec="$(sqlite3 "$tmp_db" "
      SELECT CAST((julianday('now') - julianday(
        CASE typeof(c) WHEN 'integer' THEN datetime(c, 'unixepoch') ELSE datetime(c) END
      )) * 86400 AS INTEGER)
      FROM (SELECT created AS c FROM _logs ORDER BY created DESC LIMIT 1);
    ")" || {
      log "auxiliary.db: could not compute age of latest created"
      exit 1
    }
    log "auxiliary.db latest _logs.created: ${latest} (age ~ ${age_sec}s)"
    if ((age_sec > 86400)); then
      logs_stale=1
    fi
  fi
done

if ((logs_stale)); then
  log "Latest _logs.created is older than 1 day; skipping heartbeat"
  exit 1
fi

if [[ -n "${HEARTBEAT_URL:-}" ]]; then
  log "Sending heartbeat to ${HEARTBEAT_URL}"
  curl -fsS --max-time 30 -o /dev/null "$HEARTBEAT_URL"
  log "Heartbeat OK"
else
  log "HEARTBEAT_URL not set; skipping heartbeat"
fi

log "Done"
