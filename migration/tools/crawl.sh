#!/usr/bin/env bash
# Download every page of the new and the old site, to compare them with crawl-compare.py.
#
#   migration/tools/crawl.sh <output folder> [new|old|both]
#
# The list of pages comes from the migrated database: every visible standard page under
# CRAWL_ROOT_PAGE, in each language of CRAWL_LANGUAGES (see config.sh).
# The new site is fetched from inside its PHP container, by slug. The old site (a DDEV or Docker
# Compose project, CRAWL_OLD_DIR) is fetched from inside its web container, by default by page uid and language
# uid, so that both sites serve the same page for the same uid whatever their URLs are.
# CRAWL_OLD_BY=slug fetches the old site by the same slug as the new one instead: it also tests
# that the old URLs still exist, and needs an old site with slugs (TYPO3 9.5 or later).
# Output: <out>/urls.tsv, <out>/new/<uid>-<language>.html (+ .status), same under <out>/old.
source "$(dirname "$0")/../lib.sh"

out="${1:?usage: $MIGRATION_REL/tools/crawl.sh <output folder> [new|old|both]}"
which="${2:-both}"
: "${CRAWL_ROOT_PAGE:=1}"
: "${CRAWL_LANGUAGES:=0:}"
: "${CRAWL_OLD_DIR:=}"
: "${CRAWL_OLD_PATH:=/index.php?id=%s&L=%s}"
: "${CRAWL_OLD_BY:=uid}"
: "${CRAWL_NEW_BASE:=http://apache}"
: "${CRAWL_NEW_HOST:=\$TM_BASE_DOMAIN}"
: "${CRAWL_JOBS:=3}"
: "${CRAWL_TIMEOUT:=120}"
[[ "$CRAWL_ROOT_PAGE" =~ ^[0-9]+$ ]] || fail "CRAWL_ROOT_PAGE must be a page uid"
mkdir -p "$out/new" "$out/old"
out="$(cd "$out" && pwd)"

# One SELECT per language: uid of the default-language page, language uid, path on the new site.
query="WITH RECURSIVE tree AS (
    SELECT uid FROM pages WHERE uid = $CRAWL_ROOT_PAGE
    UNION ALL
    SELECT p.uid FROM pages AS p INNER JOIN tree ON p.pid = tree.uid
    WHERE p.sys_language_uid = 0 AND p.deleted = 0
)"
union=""
for entry in $CRAWL_LANGUAGES; do
    lang="${entry%%:*}"
    prefix="${entry#*:}"
    [[ "$lang" =~ ^[0-9]+$ ]] || fail "CRAWL_LANGUAGES: \"$entry\" is not <language uid>:<prefix>"
    [[ "$prefix" =~ ^[A-Za-z0-9/_-]*$ ]] || fail "CRAWL_LANGUAGES: unexpected characters in prefix \"$prefix\""
    if [ "$lang" = 0 ]; then
        query+="$union
SELECT p.uid, 0 AS lang, CONCAT('$prefix', p.slug) AS path
FROM pages AS p INNER JOIN tree ON tree.uid = p.uid
WHERE p.doktype = 1 AND p.hidden = 0 AND p.deleted = 0"
    else
        query+="$union
SELECT t.l10n_parent, $lang, CONCAT('$prefix', t.slug)
FROM pages AS t INNER JOIN tree ON tree.uid = t.l10n_parent
INNER JOIN pages AS p ON p.uid = t.l10n_parent
WHERE t.sys_language_uid = $lang AND t.doktype = 1 AND t.hidden = 0 AND t.deleted = 0
  AND p.hidden = 0 AND p.deleted = 0"
    fi
    union="
UNION ALL"
done
echo "$query
ORDER BY 1, 2" | sql --batch --skip-column-names > "$out/urls.tsv"
count="$(wc -l < "$out/urls.tsv")"
echo "$count pages to compare"
[ "$count" -gt 0 ] || fail "no page found under page $CRAWL_ROOT_PAGE"

# Runs inside a container: reads "uid language url" and writes body and status to /tmp/crawl.
fetch='mkdir -p /tmp/crawl && cd /tmp/crawl && rm -f ./* && xargs -P "$JOBS" -L 1 sh -c '"'"'
    code=$(curl -sk -o "$0-$1.html" -w "%{http_code} %{redirect_url}" -H "Host: $HOST" -H "X-Forwarded-Proto: https" --max-time "$TIMEOUT" "$BASE$2")
    echo "$code" > "$0-$1.status"'"'"

ddev_host() {
    (cd "$1" && ddev describe -j) \
        | python3 -c 'import json,sys; print(json.load(sys.stdin)["raw"]["primary_url"].split("//")[1])'
}

if [ "$which" = new ] || [ "$which" = both ]; then
    step "Downloading the new site"
    if [ "$MIGRATION_ENV" = ddev ]; then
        host="$(ddev_host "$PROJECT_DIR")"
        awk -F'\t' '{print $1, $2, $3}' "$out/urls.tsv" \
            | ddev exec -s web "export JOBS=$CRAWL_JOBS TIMEOUT=$CRAWL_TIMEOUT BASE=http://localhost HOST=$host; $fetch"
        ddev exec -s web tar -C /tmp/crawl -cf - . | tar -C "$out/new" -xf -
    else
        awk -F'\t' '{print $1, $2, $3}' "$out/urls.tsv" \
            | php_exec sh -c "export JOBS=$CRAWL_JOBS TIMEOUT=$CRAWL_TIMEOUT BASE=$CRAWL_NEW_BASE HOST=$CRAWL_NEW_HOST; $fetch"
        php_exec tar -C /tmp/crawl -cf - . | tar -C "$out/new" -xf -
    fi
fi

if [ "$which" = old ] || [ "$which" = both ]; then
    step "Downloading the old site"
    require_old_site
    old_dir="$(cd "$CRAWL_OLD_DIR" && pwd)"
    # The old site is a DDEV project when its folder has a .ddev/config.yaml, otherwise a Docker
    # Compose project whose service CRAWL_OLD_SERVICE runs PHP and can reach the web server at
    # CRAWL_OLD_BASE.
    : "${CRAWL_OLD_SERVICE:=web}"
    : "${CRAWL_OLD_BASE:=http://localhost}"
    : "${CRAWL_OLD_HOST:=\$TM_BASE_DOMAIN}"
    if [ -r "$old_dir/.ddev/config.yaml" ]; then
        host="$(ddev_host "$old_dir")"
        old_exec() { (cd "$old_dir" && ddev exec -s web "$1"); }
        old_env="BASE=http://localhost HOST=$host"
    else
        [ -n "$(cd "$old_dir" && env -i PATH="$PATH" HOME="$HOME" docker-compose ps -q --status running "$CRAWL_OLD_SERVICE" 2>/dev/null)" ] \
            || fail "the old site is not running: (cd $CRAWL_OLD_DIR && docker-compose up -d)"
        # lib.sh exported this project's .env: start from an empty environment so the old site reads its own.
        old_exec() { (cd "$old_dir" && env -i PATH="$PATH" HOME="$HOME" docker-compose exec -T -u "$MIGRATION_PHP_USER" "$CRAWL_OLD_SERVICE" sh -c "$1"); }
        old_env="BASE=$CRAWL_OLD_BASE HOST=$CRAWL_OLD_HOST"
    fi
    # shellcheck disable=SC2059
    while IFS=$'\t' read -r uid lang path; do
        if [ "$CRAWL_OLD_BY" = slug ]; then
            printf "%s %s %s\n" "$uid" "$lang" "$path"
        else
            printf "%s %s $CRAWL_OLD_PATH\n" "$uid" "$lang" "$uid" "$lang"
        fi
    done < "$out/urls.tsv" \
        | old_exec "export JOBS=$CRAWL_JOBS TIMEOUT=$CRAWL_TIMEOUT $old_env; $fetch"
    old_exec "tar -C /tmp/crawl -cf - ." | tar -C "$out/old" -xf -
fi

step "Done: $out"
echo "Next: $MIGRATION_REL/tools/crawl-compare.py $out"
