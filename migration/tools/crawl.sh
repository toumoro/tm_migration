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
#
# Second pass (CRAWL_FOLLOW=1, the default): tools/crawl-harvest.py reads the downloaded pages
# and lists a bounded sample of the parameterised links they hold (a news item, an archive, a
# category: the views of a plugin that no row of "pages" stands for) and the lines of
# migration/crawl-urls.txt. That list is fixed before it is downloaded and nothing found on
# these URLs is followed, so the crawl cannot loop. See crawl-harvest.py for the limits.
# On the new site the script also flushes the caches first (CRAWL_FLUSH_CACHE=0 to skip), so
# that every page is really rendered, requests each script, stylesheet and image once, and keeps
# what the crawl added to var/log/typo3_*.log.
# Output: <out>/urls.tsv, <out>/new/<uid>-<language>.html (+ .status), same under <out>/old.
# <out>/follow.tsv and its files f<hash>-0.html in the same folders, <out>/content-types.tsv,
# <out>/assets.tsv, <out>/assets.status, <out>/log-new.txt, and for the forms of crawl-forms.txt
# <out>/forms-requests.tsv, <out>/forms-submitted.tsv and the answers s<hash>-0.html.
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
: "${CRAWL_FOLLOW:=1}"
: "${CRAWL_FLUSH_CACHE:=1}"
: "${CRAWL_OLD_SERVICE:=web}"
: "${CRAWL_OLD_BASE:=http://localhost}"
: "${CRAWL_OLD_HOST:=\$TM_BASE_DOMAIN}"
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

# Content types in use on the compared pages, for the coverage table of crawl-compare.py.
echo "WITH RECURSIVE tree AS (
    SELECT uid FROM pages WHERE uid = $CRAWL_ROOT_PAGE
    UNION ALL
    SELECT p.uid FROM pages AS p INNER JOIN tree ON p.pid = tree.uid
    WHERE p.sys_language_uid = 0 AND p.deleted = 0
)
SELECT c.pid, c.CType, COUNT(*)
FROM tt_content AS c INNER JOIN tree ON tree.uid = c.pid
INNER JOIN pages AS p ON p.uid = c.pid
WHERE c.deleted = 0 AND c.hidden = 0 AND p.hidden = 0 AND p.doktype = 1
GROUP BY c.pid, c.CType ORDER BY 1, 2" | sql --batch --skip-column-names > "$out/content-types.tsv"

# Run inside a container. fetch reads "key language url [data]" and writes body and status to
# /tmp/crawl. With a fourth word the request is a form submission: redirects are followed with
# the cookies received, and the word is the body of the POST ("-" for a GET form). probe reads "key url" and prints "key status".
fetch='mkdir -p /tmp/crawl && cd /tmp/crawl && rm -f ./* && xargs -r -P "$JOBS" -L 1 sh -c '"'"'
    extra=""
    if [ -n "$3" ]; then extra="-L --max-redirs 5 -b $0.jar -c $0.jar"; fi
    if [ -n "$3" ] && [ "$3" != - ]; then extra="$extra --data $3"; fi
    code=$(curl -sk -o "$0-$1.html" -w "%{http_code} %{redirect_url}" -H "Host: $HOST" -H "X-Forwarded-Proto: https" --max-time "$TIMEOUT" $extra "$BASE$2")
    echo "$code" > "$0-$1.status"
    rm -f "$0.jar"'"'"
probe='xargs -r -P "$JOBS" -L 1 sh -c '"'"'
    echo "$0 $(curl -sk -o /dev/null -w "%{http_code}" -H "Host: $HOST" -H "X-Forwarded-Proto: https" --max-time "$TIMEOUT" "$BASE$1")"'"'"

do_new=0
do_old=0
case "$which" in
    new) do_new=1 ;;
    old) do_old=1 ;;
    both) do_new=1; do_old=1 ;;
    *) fail "second argument: new, old or both" ;;
esac

# new_run / old_run: run a shell script in the web container of the site, with JOBS, TIMEOUT,
# BASE and HOST set. Standard input and output are those of the script.
if [ "$do_new" = 1 ]; then
    if [ "$MIGRATION_ENV" = ddev ]; then
        new_host="$(ddev_host "$PROJECT_DIR")"
        new_run() { ddev exec -s web "export JOBS=$CRAWL_JOBS TIMEOUT=$CRAWL_TIMEOUT BASE=http://localhost HOST=$new_host; $1"; }
    else
        new_run() { php_exec sh -c "export JOBS=$CRAWL_JOBS TIMEOUT=$CRAWL_TIMEOUT BASE=$CRAWL_NEW_BASE HOST=$CRAWL_NEW_HOST; $1"; }
    fi
fi
if [ "$do_old" = 1 ]; then
    require_old_site
    old_dir="$(cd "$CRAWL_OLD_DIR" && pwd)"
    # The old site is a DDEV project when its folder has a .ddev/config.yaml, otherwise a Docker
    # Compose project whose service CRAWL_OLD_SERVICE runs PHP and can reach the web server at
    # CRAWL_OLD_BASE.
    if [ -r "$old_dir/.ddev/config.yaml" ]; then
        old_host="$(ddev_host "$old_dir")"
        old_run() { (cd "$old_dir" && ddev exec -s web "export JOBS=$CRAWL_JOBS TIMEOUT=$CRAWL_TIMEOUT BASE=http://localhost HOST=$old_host; $1"); }
    else
        [ -n "$(cd "$old_dir" && env -i PATH="$PATH" HOME="$HOME" docker-compose ps -q --status running "$CRAWL_OLD_SERVICE" 2>/dev/null)" ] \
            || fail "the old site is not running: (cd $CRAWL_OLD_DIR && docker-compose up -d)"
        # lib.sh exported this project's .env: start from an empty environment so the old site reads its own.
        old_run() { (cd "$old_dir" && env -i PATH="$PATH" HOME="$HOME" docker-compose exec -T -u "$MIGRATION_PHP_USER" "$CRAWL_OLD_SERVICE" sh -c "export JOBS=$CRAWL_JOBS TIMEOUT=$CRAWL_TIMEOUT BASE=$CRAWL_OLD_BASE HOST=$CRAWL_OLD_HOST; $1"); }
    fi
fi
# download <new|old>: standard input is "key language url", the files land in <out>/<site>.
download() {
    "${1}_run" "$fetch"
    "${1}_run" 'tar -C /tmp/crawl -cf - .' | tar -C "$out/$1" -xf -
}

if [ "$do_new" = 1 ]; then
    step "Downloading the new site"
    if [ "$CRAWL_FLUSH_CACHE" = 1 ]; then
        typo3 cache:flush > /dev/null
    fi
    # Size of each log file now: what the crawl appends is kept at the end.
    : > "$out/log-sizes.txt"
    for log in "$PROJECT_DIR"/var/log/typo3_*.log; do
        [ -f "$log" ] && echo "$(wc -c < "$log") $log" >> "$out/log-sizes.txt"
    done
    awk -F'\t' '{print $1, $2, $3}' "$out/urls.tsv" | download new
fi

if [ "$do_old" = 1 ]; then
    step "Downloading the old site"
    # shellcheck disable=SC2059
    while IFS=$'\t' read -r uid lang path; do
        if [ "$CRAWL_OLD_BY" = slug ]; then
            printf "%s %s %s\n" "$uid" "$lang" "$path"
        else
            printf "%s %s $CRAWL_OLD_PATH\n" "$uid" "$lang" "$uid" "$lang"
        fi
    done < "$out/urls.tsv" | download old
fi

if [ "$CRAWL_FOLLOW" = 1 ]; then
    step "Links with parameters found in the pages"
    "$MIGRATION_DIR/tools/crawl-harvest.py" links "$out"
    if [ "$do_new" = 1 ]; then
        awk -F'\t' '$3 != "" {print $1, $2, $3}' "$out/follow.tsv" | download new
    fi
    if [ "$do_old" = 1 ]; then
        awk -F'\t' '$4 != "" {print $1, $2, $4}' "$out/follow.tsv" | download old
    fi
else
    rm -f "$out/follow.tsv" "$out/follow-summary.tsv"
fi

rm -f "$out/forms-requests.tsv" "$out/forms-submitted.tsv"
if grep -qvE '^[[:space:]]*(#|$)' "$MIGRATION_DIR/crawl-forms.txt" 2>/dev/null; then
    step "Forms of $MIGRATION_REL/crawl-forms.txt"
    "$MIGRATION_DIR/tools/crawl-harvest.py" forms "$out"
    for site in new old; do
        enabled="do_$site"
        if [ "${!enabled}" = 1 ]; then
            awk -F'\t' -v site="$site" '$2 == site {print $1, 0, $4, $5}' "$out/forms-requests.tsv" | download "$site"
        fi
    done
fi

if [ "$do_new" = 1 ]; then
    step "Scripts, stylesheets and images of the new site"
    "$MIGRATION_DIR/tools/crawl-harvest.py" assets "$out"
    awk -F'\t' '{print $1, $3}' "$out/assets.tsv" | new_run "$probe" > "$out/assets.status"

    # What the crawl added to the TYPO3 logs (deprecations aside).
    : > "$out/log-new.txt"
    for log in "$PROJECT_DIR"/var/log/typo3_*.log; do
        case "$log" in *deprecations*) continue ;; esac
        [ -f "$log" ] || continue
        before="$(awk -v f="$log" '{size = $1; sub(/^[0-9]+ /, "")} $0 == f {print size}' "$out/log-sizes.txt")"
        tail -c "+$(( ${before:-0} + 1 ))" "$log" >> "$out/log-new.txt"
    done
    rm -f "$out/log-sizes.txt"
fi

step "Done: $out"
echo "Next: $MIGRATION_REL/tools/crawl-compare.py $out"
