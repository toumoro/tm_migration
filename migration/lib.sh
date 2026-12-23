#!/usr/bin/env bash
# Functions shared by the migration scripts. Include with: source "$(dirname "$0")/lib.sh"
set -euo pipefail

MIGRATION_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$MIGRATION_DIR")"
# Path of this folder relative to the project root, as seen from inside the PHP container.
MIGRATION_REL="$(basename "$MIGRATION_DIR")"
cd "$PROJECT_DIR"

# shellcheck disable=SC1091
[ -r "$MIGRATION_DIR/config.sh" ] && source "$MIGRATION_DIR/config.sh"

: "${MIGRATION_PHP_SERVICE:=php-fpm}"
: "${MIGRATION_DB_SERVICE:=db}"
: "${MIGRATION_PHP_USER:=www-data}"
: "${MIGRATION_PHP_WORKDIR:=/var/www}"
: "${MIGRATION_MANAGE_PACKAGE:=0}"
declare -p MIGRATION_EXTRA_WIZARDS >/dev/null 2>&1 || MIGRATION_EXTRA_WIZARDS=()
declare -p MIGRATION_POST_COMMANDS >/dev/null 2>&1 || MIGRATION_POST_COMMANDS=()

# Environment: the one already running, Docker Compose first. To force one:
# MIGRATION_ENV=docker or MIGRATION_ENV=ddev.
# Detection never calls "ddev exec": that would start a stopped DDEV project.
if [ -z "${MIGRATION_ENV:-}" ]; then
    if [ -n "$(docker-compose ps -q --status running "$MIGRATION_PHP_SERVICE" 2>/dev/null)" ]; then
        MIGRATION_ENV=docker
    elif command -v ddev >/dev/null 2>&1 && [ -r .ddev/config.yaml ] \
        && [ -n "$(docker ps -q --filter "name=^ddev-$(sed -n 's/^name: *//p' .ddev/config.yaml)-web$")" ]; then
        MIGRATION_ENV=ddev
    else
        echo "FAILED: no running environment (start Docker Compose or DDEV first)" >&2
        exit 1
    fi
fi
export MIGRATION_ENV
echo "Environment: $MIGRATION_ENV"

if [ "$MIGRATION_ENV" = docker ] && [ -r "$PROJECT_DIR/.env" ]; then
    # shellcheck disable=SC1091
    set -a; source "$PROJECT_DIR/.env"; set +a
fi

# Run a command in the PHP container, at the project root, as the right user.
php_exec() {
    if [ "$MIGRATION_ENV" = ddev ]; then
        ddev exec "$@"
    else
        docker-compose exec -T -u "$MIGRATION_PHP_USER" -w "$MIGRATION_PHP_WORKDIR" "$MIGRATION_PHP_SERVICE" "$@"
    fi
}

typo3() {
    php_exec vendor/bin/typo3 "$@"
}

# MySQL client on the project database. Reads SQL on standard input.
sql() {
    if [ "$MIGRATION_ENV" = ddev ]; then
        ddev mysql "$@"
    else
        docker-compose exec -T -e MYSQL_PWD="$MYSQL_PASSWORD" "$MIGRATION_DB_SERVICE" \
            mysql -u"$MYSQL_USER" "$MYSQL_DATABASE" "$@"
    fi
}

# MySQL client as administrator, no database selected.
sql_root() {
    if [ "$MIGRATION_ENV" = ddev ]; then
        ddev mysql -uroot -proot "$@"
    else
        docker-compose exec -T -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$MIGRATION_DB_SERVICE" mysql -uroot "$@"
    fi
}

db_name() {
    if [ "$MIGRATION_ENV" = ddev ]; then echo db; else echo "$MYSQL_DATABASE"; fi
}

db_user() {
    if [ "$MIGRATION_ENV" = ddev ]; then echo db; else echo "$MYSQL_USER"; fi
}

# Does the TYPO3 console really start? Unmigrated code of an old extension can end the process
# with a plain "die()", exit code 0: every command would then seem to succeed and do nothing.
require_console() {
    local out
    out="$(typo3 list --raw 2>&1 || true)"
    if ! grep -q '^referenceindex:update' <<<"$out"; then
        echo "$out" | head -n 20 >&2
        fail "the TYPO3 console does not start properly (see above)"
    fi
    if ! typo3 tmupgrade:run --help >/dev/null 2>&1; then
        fail "the tmupgrade commands are not available: is toumoro/tm-migration installed?"
    fi
}

# The old site is the reference of the whole process. Its folder is asked for, never guessed.
# Host name of the DDEV project in folder $1.
ddev_host() {
    (cd "$1" && ddev describe -j) \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["raw"]["primary_url"].split("//")[1])'
}

require_old_site() {
    if [ -z "${CRAWL_OLD_DIR:-}" ]; then
        fail "CRAWL_OLD_DIR is empty in $MIGRATION_REL/config.sh. Ask the person responsible for the project where the old site's folder is (and which dump is the reference), then set it. Do not guess it."
    fi
    [ -d "$CRAWL_OLD_DIR" ] || fail "CRAWL_OLD_DIR=\"$CRAWL_OLD_DIR\" is not a folder (path relative to the project root)"
}

step() {
    echo
    echo "=================================================================="
    echo ">>> $*"
    echo "=================================================================="
}

fail() {
    echo "FAILED: $*" >&2
    exit 1
}

# tmupgrade:importsql does not fail when a statement is rejected: it writes it to the TYPO3 log.
sql_error_count() {
    local n
    n="$(cat "$PROJECT_DIR"/var/log/typo3_*.log 2>/dev/null | grep -c 'SQL migration error' || true)"
    echo "${n:-0}"
}

# Run the .sql files of a folder of this directory with tmupgrade:importsql, and fail if a
# statement was rejected.
import_sql_dir() {
    local dir="$MIGRATION_REL/$1" before after
    if ! compgen -G "$PROJECT_DIR/$dir/*.sql" >/dev/null; then
        echo "No .sql file in $dir"
        return 0
    fi
    before="$(sql_error_count)"
    typo3 tmupgrade:importsql -d "$dir"
    after="$(sql_error_count)"
    if [ "$after" -gt "$before" ]; then
        grep -h 'SQL migration error' "$PROJECT_DIR"/var/log/typo3_*.log | tail -n "$((after - before))" >&2
        fail "$((after - before)) statement(s) rejected in $dir"
    fi
}
