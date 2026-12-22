#!/usr/bin/env bash
# Definition of done of the migration preparation. Reads files only (no container needed) and
# lists what is still missing. The preparation is not finished until this script passes.
#
#   migration/checklist.sh
set -uo pipefail

MIGRATION_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$MIGRATION_DIR")"
cd "$PROJECT_DIR" || exit 1
# shellcheck disable=SC1091
[ -r "$MIGRATION_DIR/config.sh" ] && source "$MIGRATION_DIR/config.sh"
: "${MIGRATION_ANONYMIZED_DUMP:=latest_anonymized.sql}"
: "${MIGRATION_FILES:=}"
: "${CRAWL_OLD_DIR:=}"

missing=0
ok() { echo "ok      $*"; }
todo() { missing=$((missing + 1)); echo "MISSING $*"; }

# 1. Old site
if [ -n "$CRAWL_OLD_DIR" ] && [ -d "$CRAWL_OLD_DIR" ]; then
    ok "old site folder: $CRAWL_OLD_DIR"
else
    todo "old site folder: set CRAWL_OLD_DIR in config.sh (ask for it, do not guess)"
fi

# 2. A full rehearsal passed
passed="$(grep -l 'Rehearsal passed' var/log/migration-*.log 2>/dev/null | sort | tail -n 1)"
if [ -n "$passed" ]; then
    ok "full rehearsal passed: $passed"
else
    todo "no passing rehearsal: migration/rehearse.sh <dump>"
fi

# 3. Anonymised dump, and a rehearsal that passed from it
if [ ! -r .github/anonymize.yml ]; then
    todo "anonymisation rules: .github/anonymize.yml does not exist"
elif [ ! -s "$MIGRATION_ANONYMIZED_DUMP" ]; then
    todo "anonymised dump: migration/tools/anonymize-dump.sh <dump> $MIGRATION_ANONYMIZED_DUMP"
else
    ok "anonymised dump: $MIGRATION_ANONYMIZED_DUMP"
    name="$(basename "$MIGRATION_ANONYMIZED_DUMP")"
    from_anonymised=""
    for log in $(grep -l 'Rehearsal passed' var/log/migration-*.log 2>/dev/null); do
        grep -q ">>> Importing .*$name" "$log" && from_anonymised="$log"
    done
    if [ -n "$from_anonymised" ]; then
        ok "rehearsal passed from the anonymised dump: $from_anonymised"
    else
        todo "no passing rehearsal from the anonymised dump: migration/rehearse.sh $MIGRATION_ANONYMIZED_DUMP"
    fi
fi

# 4. Files: placeholders or the real ones
case "$MIGRATION_FILES" in
    filefill)
        if grep -q '/filefill"' composer.lock 2>/dev/null; then
            ok "files: filefill is installed"
        else
            todo "files: MIGRATION_FILES=filefill but no filefill package in composer.lock"
        fi
        ;;
    real)
        if [ -n "$(find public/fileadmin -type f -not -name '.*' 2>/dev/null | head -n 1)" ]; then
            ok "files: real files in public/fileadmin"
        else
            todo "files: MIGRATION_FILES=real but public/fileadmin holds no file"
        fi
        ;;
    *)
        todo "files: set MIGRATION_FILES=filefill or MIGRATION_FILES=real in config.sh (ask which)"
        ;;
esac

# 5. Comparison with the old site
report="$(ls -t var/crawl/*/report.tsv 2>/dev/null | head -n 1)"
if [ -z "$report" ]; then
    todo "no comparison: migration/tools/crawl.sh var/crawl/<name>, then tools/crawl-compare.py"
elif grep -q 'NEW SITE: error' "$report"; then
    todo "comparison: $(grep -c 'NEW SITE: error' "$report") page(s) of the new site in error ($report)"
else
    ok "comparison without error on the new site: $report"
fi

echo
if [ "$missing" -gt 0 ]; then
    echo "$missing item(s) missing: the preparation is not finished."
    exit 1
fi
echo "Everything is in place."
