# litestream-verifier

Scheduled **integrity checks** for [Litestream](https://litestream.io/) replicas. Use it to prove your object-storage backups are restorable and up-to-date.

## Why this exists

[Litestream](https://litestream.io/) continuously replicates SQLite to object storage, but replication can **stall**, access to the bucket can **break** (keys, policies, endpoints), and backups can be **corrupt** or **unrestorable** without anyone noticing. The worst time to learn that is during an incident, when you are already facing **catastrophic data loss** and need a restore that actually works.

## What you get

**litestream-verifier** runs on a schedule, **restores** your configured databases from the replica into throwaway files, runs SQLite **`PRAGMA integrity_check`** on each copy, and (for PocketBase setups) checks that logs data in **`auxiliary.db`** still looks **recent**—so you get an early signal that backups are both **intact** and **up to date**.

## Built for PocketBase + Litestream

This project targets **[PocketBase](https://pocketbase.io/)** with Litestream: PocketBase stores data in SQLite files (for example **`data.db`** and **`auxiliary.db`** for the logs database). The **`_logs`** collection and **`created`** column come from PocketBase; the optional **recency** step (see below) compares the **newest log row’s time** against “now” so a silent stall is harder to miss. When everything passes, the container can **`GET`** an optional **`HEARTBEAT_URL`**, then deletes the temp files.

## Quick start

1. Copy **`.env.example`** to **`.env`** and fill in values (see [Environment variables](#environment-variables)).

2. Build and run:

   ```bash
   docker compose up -d --build
   ```

3. Run a verification once (does not wait for cron):

   ```bash
   docker compose run --rm litestream-verify /usr/local/bin/verify.sh
   ```

Restart the container after changing **`REPLICAS`** or S3 settings so **`/config/litestream.yml`** is regenerated.

## Configure `REPLICAS`

Use a single variable: comma-separated pairs:

```text
/path/to/primary.db:replica
```

| Part | Meaning |
|------|--------|
| **Left** | Path of the SQLite file **on the server that runs `litestream replicate`** (must start with **`/`**). Must match the `path:` for that DB in your live Litestream config. |
| **Right** | **Where Litestream stores that database’s backup inside the bucket**—the same string as the replica **`path:`** in your Litestream YAML (e.g. `db` or `logs`). It is **not** a full URL: objects live under `s3://YOUR_BUCKET/<right-hand-side>/…`. Use a slash if you use a nested prefix (e.g. `backups/db`). |

If you are unsure what to put on the right, open your production **`litestream.yml`** and copy the **`path:`** value under the S3 replica for that database.

Example:

```env
REPLICAS=/data/data.db:db,/data/auxiliary.db:logs
```

## Environment variables

| Variable | Required | Description |
|----------|----------|-------------|
| **`REPLICAS`** | yes | Comma-separated **`/path/to/primary.db:replica`** pairs—see [Configure `REPLICAS`](#configure-replicas). |
| **`S3_BUCKET`** | yes | Bucket name (expanded in generated config). |
| **`S3_ENDPOINT`** | yes | S3 API endpoint URL (e.g. AWS or S3-compatible). |
| **`S3_REGION`** | yes | Region (e.g. `us-east-1`). |
| **`S3_ACCESS_KEY_ID`** | yes | In container env so Litestream can expand `${S3_ACCESS_KEY_ID}` in generated `litestream.yml`. |
| **`S3_SECRET_ACCESS_KEY`** | yes | Same for the secret key. |
| **`CRON_SCHEDULE`** | no | Five-field cron, **UTC**. Default if unset/empty: `0 2 * * *` (02:00 daily). |
| **`HEARTBEAT_URL`** | no | If set, a successful run sends HTTP **GET** after all checks pass, including the [PocketBase logs check](#pocketbase-logs-and-heartbeat) when **`auxiliary.db`** is listed. |

Compose sets **`LITESTREAM_CONFIG=/config/litestream.yml`**; you normally do not change it.

## PocketBase logs and heartbeat

**Recency:** the verifier reads the **timestamp of the newest row** in PocketBase’s **`_logs`** collection (on the restored file). If that time is **more than 24 hours** behind now, the run **fails** and the heartbeat is **skipped**—so you do not get an “all OK” ping when log activity has gone quiet (replication stalled, app stuck, etc.). This is **not** a generic “data freshness” score; it is one concrete row’s **age**.

In a typical PocketBase + Litestream layout, **`auxiliary.db`** is the logs SQLite file on the primary.

If **`REPLICAS`** includes a path whose **filename is `auxiliary.db`** (e.g. `/data/auxiliary.db`), after a successful **`PRAGMA integrity_check`** the verifier:

1. Runs `SELECT created FROM _logs ORDER BY created DESC LIMIT 1` and logs the value and approximate age in seconds.
2. Treats the row as **stale** if it is **strictly older than 24 hours** (UTC). Integer **`created`** values are interpreted as Unix time; other types go through SQLite’s `datetime()` for age.

If **`_logs` is empty**, age cannot be computed, or the latest row is too old, the script **exits with code 1** and **does not** call **`HEARTBEAT_URL`**—so a stalled replica cannot keep a “green” heartbeat.

If you **do not** list an **`auxiliary.db`** path, this check is skipped; heartbeat behavior is unchanged when **`HEARTBEAT_URL`** is set.

## How it works (internals)

1. On start, **`generate-litestream-config.sh`** writes **`/config/litestream.yml`** from your environment (S3 settings + one `dbs` entry per **`REPLICAS`** pair).
2. **`entrypoint.sh`** writes **`/etc/crontab`** for [supercronic](https://github.com/aptible/supercronic) using **`CRON_SCHEDULE`**.
3. **`verify.sh`** restores each DB to **`/tmp`**, runs **`sqlite3`** integrity (and the **`auxiliary.db`** steps above), optionally **`GET`**s **`HEARTBEAT_URL`**, then deletes temp files.

## Requirements

- **Docker** with Compose
- **S3-compatible** storage and credentials that can **read** the bucket folders you list on the right side of **`REPLICAS`**
- **Matching paths:** your live **`litestream replicate`** config must use the **same** logical `path:` (left side) and replica **`path:`** (right side, folder in the bucket) as the generated file. If they differ, restore can fail with **no matching backups found** (Litestream keys metadata by the logical path).

## Examples: bucket folder per database

- **`REPLICAS=/data/data.db:db,/data/auxiliary.db:logs`** → primary file paths **`/data/data.db`** and **`/data/auxiliary.db`**; backups live under **`…/db/…`** and **`…/logs/…`** in the bucket.
- **`REPLICAS=/data/data.db:backups/db`** → primary **`/data/data.db`**; backup objects use the prefix **`backups/db/`** inside the bucket.

## Repository layout

| Path | Role |
|------|------|
| `Dockerfile` | Alpine: Litestream **0.5.x**, sqlite, curl, yq, supercronic, scripts |
| `docker-compose.yml` | Service definition and env wiring |
| `entrypoint.sh` | Generates `litestream.yml` and `/etc/crontab`, then runs the main command |
| `generate-litestream-config.sh` | Emits Litestream YAML to stdout |
| `verify.sh` | Restore → integrity → optional **`auxiliary.db`** / `_logs` → optional heartbeat → cleanup |
| `litestream.example.yml` | Example generated shape (not mounted at runtime) |
| `crontab` | Reference only; schedule comes from **`CRON_SCHEDULE`** |

## References

- [Litestream restore](https://litestream.io/reference/restore/)
- [Litestream configuration](https://litestream.io/reference/config/)
