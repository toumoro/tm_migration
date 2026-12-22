#!/usr/bin/env bash
# Replace the project database with a dump of the old site.
#
#   migration/import-db.sh <dump.sql|dump.sql.gz> [more.sql ...]
#
# The first file is the full dump. The following ones (a separate be_users dump, for example)
# are imported on top. The rows of the tables listed in import-skip-tables.txt are not imported
# (their structure is): large tables that are rebuilt. To import everything:
# MIGRATION_IMPORT_ALL=1.
source "$(dirname "$0")/lib.sh"

[ "$#" -ge 1 ] || fail "usage: $MIGRATION_REL/import-db.sh <dump.sql|dump.sql.gz> [more.sql ...]"
for f in "$@"; do [ -r "$f" ] || fail "cannot read $f"; done

# Safety net: this script destroys the database.
context="$(php_exec printenv TYPO3_CONTEXT || true)"
case "$context" in
    Development*) ;;
    *) fail "TYPO3_CONTEXT is \"$context\": the import is only allowed in a Development context" ;;
esac

read_dump() {
    case "$1" in
        *.gz) gzip -dc "$1" ;;
        *) cat "$1" ;;
    esac
}

db="$(db_name)"
step "Recreating database \"$db\""
sql_root -e "DROP DATABASE IF EXISTS \`$db\`; CREATE DATABASE \`$db\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci; GRANT ALL ON \`$db\`.* TO '$(db_user)'@'%';"

skip_file="$MIGRATION_DIR/import-skip-tables.txt"
skip_pattern=""
if [ -z "${MIGRATION_IMPORT_ALL:-}" ] && [ -r "$skip_file" ]; then
    skip_pattern="$(grep -v '^[[:space:]]*\(#\|$\)' "$skip_file" | paste -sd'|' - || true)"
fi

first=1
for f in "$@"; do
    step "Importing $f"
    if [ "$first" = 1 ] && [ -n "$skip_pattern" ]; then
        echo "Rows not imported: $skip_pattern"
        read_dump "$f" | grep -v -E "^INSERT INTO \`($skip_pattern)\` " | sql
    else
        read_dump "$f" | sql
    fi
    first=0
done

step "Import finished"
echo "SELECT COUNT(*) AS imported_tables FROM information_schema.tables WHERE table_schema = '$db';" | sql
