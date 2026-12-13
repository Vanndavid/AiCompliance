#!/usr/bin/env bash
# Dumps the production database with pg_dump -Fc, keeps the newest dumps on
# this server and copies each dump to S3.
#
#   pg-backup.sh nightly    from cron; any failure, upload included, exits non-zero
#   pg-backup.sh predeploy  from deploy.yml before migrations; the local dump is
#                           the restore point, so a failed upload only warns
#
# Runs on the VPS host, not in a container: Postgres is only on the internal
# "db" network, which has no internet access. The upload runs in a throwaway
# aws-cli container on the default network, so the host needs only Docker.
#
# Settings come from backup.env next to docker-compose.prod.yml (mode 600, see
# ops/backup.env.example), or the file named by BACKUP_ENV_FILE.

set -euo pipefail
umask 077

kind="${1:-}"
case "$kind" in
  nightly|predeploy) ;;
  *) echo "usage: $0 nightly|predeploy" >&2; exit 2 ;;
esac

app_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
env_file="${BACKUP_ENV_FILE:-$app_dir/backup.env}"
if [ -f "$env_file" ]; then
  set -a
  # shellcheck source=/dev/null
  . "$env_file"
  set +a
fi

container="${PG_CONTAINER:-aicompliance_postgres}"
database="${PG_DATABASE:-aicompliance}"
backup_dir="${BACKUP_DIR:-$app_dir/backups}"
keep_local="${BACKUP_KEEP_LOCAL:-7}"
s3_bucket="${BACKUP_S3_BUCKET:-}"
s3_prefix="${BACKUP_S3_PREFIX:-postgres}"
ping_url="${BACKUP_PING_URL:-}"
aws_image="${BACKUP_AWS_CLI_IMAGE:-amazon/aws-cli:2.43.7}"

log() { echo "$(date -u +%FT%TZ) [$kind] $*"; }

# Optional dead man's switch (healthchecks.io-style URL): a nightly run pings
# it on success and on failure, so a backup that fails or never runs alerts.
ping() {
  if [ -n "$ping_url" ] && [ "$kind" = nightly ]; then
    curl -fsS -m 10 --retry 3 -o /dev/null "$ping_url$1" || log "warning: ping to monitor failed"
  fi
}

tmp=""
on_exit() {
  status=$?
  [ -n "$tmp" ] && rm -f "$tmp"
  if [ "$status" -ne 0 ]; then
    log "FAILED (exit $status)"
    ping /fail
  fi
}
trap on_exit EXIT

mkdir -p "$backup_dir"
name="$database-$kind-$(date -u +%Y%m%dT%H%M%SZ).dump"
file="$backup_dir/$name"
tmp="$file.partial"

log "dumping $database from $container"
docker exec "$container" pg_dump -U postgres -Fc "$database" > "$tmp"

# Read the archive's table of contents back, so a truncated or corrupt dump
# fails here and not on the day it is needed.
docker exec -i "$container" pg_restore --list < "$tmp" > /dev/null
mv "$tmp" "$file"
tmp=""
log "wrote $file ($(du -h "$file" | cut -f1))"

# Keep the newest $keep_local dumps of this kind.
ls -1t "$backup_dir/$database-$kind-"*.dump | tail -n +"$((keep_local + 1))" | xargs -r rm -f --

upload() {
  # AWS credentials are passed by name (-e VAR), not value, so they stay off
  # the process list.
  docker run --rm \
    -v "$backup_dir:/backups:ro" \
    -e AWS_ACCESS_KEY_ID -e AWS_SECRET_ACCESS_KEY -e AWS_DEFAULT_REGION \
    "$aws_image" \
    s3 cp "/backups/$name" "s3://$s3_bucket/$s3_prefix/$kind/$name" \
    --sse AES256 --only-show-errors
}

if [ -z "$s3_bucket" ]; then
  if [ "$kind" = nightly ]; then
    log "BACKUP_S3_BUCKET is not set in $env_file; the dump exists only on this server"
    exit 1
  fi
  log "warning: BACKUP_S3_BUCKET is not set; kept the dump on this server only"
elif upload; then
  log "copied to s3://$s3_bucket/$s3_prefix/$kind/$name"
elif [ "$kind" = nightly ]; then
  log "upload to S3 failed"
  exit 1
else
  log "warning: upload to S3 failed; the local dump is still the restore point"
fi

ping ""
log "done"
