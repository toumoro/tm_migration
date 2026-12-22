#!/usr/bin/env bash
# Check the migrated database. Each file of verify/*.sql is one SELECT that lists faulty rows:
# it must return nothing.
source "$(dirname "$0")/lib.sh"

failed=0
for f in "$MIGRATION_DIR"/verify/*.sql; do
    [ -e "$f" ] || continue
    out="$(sql --batch < "$f")"
    if [ -n "$out" ]; then
        failed=$((failed + 1))
        echo "FAILED $(basename "$f")"
        echo "$out" | head -n 20 | sed 's/^/       /'
    else
        echo "ok     $(basename "$f")"
    fi
done

[ "$failed" -eq 0 ] || fail "$failed check(s) failed"
echo "All checks pass."
