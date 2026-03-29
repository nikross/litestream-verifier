#!/bin/sh
set -e
/usr/local/bin/generate-litestream-config.sh > /config/litestream.yml
CRON_SCHEDULE="${CRON_SCHEDULE:-0 2 * * *}"
printf '%s /usr/local/bin/verify.sh\n' "$CRON_SCHEDULE" > /etc/crontab
exec "$@"
