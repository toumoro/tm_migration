#!/usr/bin/env bash
# Database migration. Replayable: starts from a freshly imported dump of the old site
# (import-db.sh) and stops at the first failing step.
#
# To resume after fixing a step, without importing again: MIGRATION_FROM_STEP=4 migration/run.sh
# (a fix only counts once a full rehearsal has passed: rehearse.sh).
source "$(dirname "$0")/lib.sh"

from="${MIGRATION_FROM_STEP:-1}"
want() { [ "$from" -le "$1" ]; }

if [ "$MIGRATION_MANAGE_PACKAGE" = 1 ]; then
    step "Installing the tm-migration package"
    php_exec composer require toumoro/tm-migration
fi

require_console

if want 1; then
    step "Step 1: SQL scripts before the schema update"
    import_sql_dir before-updateschema
fi

if want 2; then
    step "Step 2: schema update (additions and changes only)"
    typo3 database:updateschema "*.add,*.change"
fi

if want 3; then
    step "Step 3: SQL scripts after the schema update"
    import_sql_dir after-updateschema
fi

if want 4; then
    step "Step 4: upgrade wizards"
    typo3 tmupgrade:run -n
    for wizard in "${MIGRATION_EXTRA_WIZARDS[@]}"; do
        typo3 tmupgrade:run "$wizard"
    done
fi

if want 5; then
    step "Step 5: SQL scripts after the upgrade wizards"
    import_sql_dir after-wizards
fi

if want 6; then
    step "Step 6: project commands"
    for command in "${MIGRATION_POST_COMMANDS[@]}"; do
        # shellcheck disable=SC2086
        typo3 $command
    done
fi

if want 7; then
    step "Step 7: reference index"
    typo3 referenceindex:update --quiet
fi

step "Step 8: flushing caches"
typo3 cache:flush

if [ "$MIGRATION_MANAGE_PACKAGE" = 1 ]; then
    step "Removing the tm-migration package"
    php_exec composer remove toumoro/tm-migration
fi

step "Migration finished"
