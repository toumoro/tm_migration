#!/usr/bin/env bash
# Full rehearsal of the migration: import the dump of the old site, migrate, verify.
#
#   migration/rehearse.sh <dump.sql|dump.sql.gz> [more.sql ...]
#
# Log: var/log/migration-<date>.log
source "$(dirname "$0")/lib.sh"

[ "$#" -ge 1 ] || fail "usage: $MIGRATION_REL/rehearse.sh <dump.sql|dump.sql.gz> [more.sql ...]"
# MIGRATION_SKIP_OLD_SITE=1: rehearse without the old site (no comparison will be possible).
[ -n "${MIGRATION_SKIP_OLD_SITE:-}" ] || require_old_site

mkdir -p "$PROJECT_DIR/var/log"
log="$PROJECT_DIR/var/log/migration-$(date +%Y%m%d-%H%M%S).log"
echo "Log: $log"

started="$(date +%s)"
{
    "$MIGRATION_DIR/import-db.sh" "$@"
    "$MIGRATION_DIR/run.sh"
    "$MIGRATION_DIR/verify.sh"
    echo "Rehearsal passed in $(( ($(date +%s) - started) / 60 )) minute(s)."
} 2>&1 | tee "$log"
