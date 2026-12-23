#!/usr/bin/env bash
# Load a sample of pages of both sites in a headless browser and compare what crawl-compare.py
# cannot see: script errors, requests that fail, position and size of the blocks.
#
#   migration/tools/browser-check.sh <folder of a finished crawl>
#
# Run it after crawl.sh, while nothing else runs on the sites. The browser runs on this machine,
# not in a container: it reaches each site at the address of its web container, with the site's
# own host name. It needs Node and a Chromium, installed once outside the project:
#
#   npm install --prefix ~/.cache/tm-migration-browser playwright-core
#   (cd ~/.cache/tm-migration-browser && npx playwright-core install chromium-headless-shell)
#
# Pages: migration/browser-pages.txt (one path per line), one page per content type, then a
# regular sample, BROWSER_PAGES_MAX in all. Settings: see config.sh.
source "$(dirname "$0")/../lib.sh"

crawl="${1:?usage: $MIGRATION_REL/tools/browser-check.sh <folder of a finished crawl>}"
[ -r "$crawl/urls.tsv" ] || fail "$crawl/urls.tsv not found: run $MIGRATION_REL/tools/crawl.sh first"
crawl="$(cd "$crawl" && pwd)"
: "${BROWSER_DIR:=$HOME/.cache/tm-migration-browser}"
: "${BROWSER_PAGES_MAX:=40}"
: "${CRAWL_NEW_BASE:=http://apache}"
: "${CRAWL_NEW_HOST:=\$TM_BASE_DOMAIN}"
: "${CRAWL_OLD_SERVICE:=web}"
: "${CRAWL_OLD_BASE:=http://localhost}"
: "${CRAWL_OLD_HOST:=\$TM_BASE_DOMAIN}"

if ! command -v node >/dev/null 2>&1 || [ ! -d "$BROWSER_DIR/node_modules/playwright-core" ]; then
    echo "The headless browser is not installed. Install it once, then run this script again:"
    echo "  npm install --prefix $BROWSER_DIR playwright-core"
    echo "  (cd $BROWSER_DIR && npx playwright-core install chromium-headless-shell)"
    command -v node >/dev/null 2>&1 || echo "Node is missing as well: install it first."
    exit 2
fi

# Prints "<host name> <address>" of the web server a container fetches at <base>.
# $1: command that runs a shell line in the container, $2: host expression, $3: base URL.
address() {
    local server="${3#*://}"
    server="${server%%[:/]*}"
    $1 "echo $2; if [ $server = localhost ]; then hostname -i; else getent hosts $server; fi" | tr '\n' ' ' | awk '{print $1, $2}'
}
new_sh() { php_exec sh -c "$1"; }
require_old_site
old_dir="$(cd "$CRAWL_OLD_DIR" && pwd)"
if [ -r "$old_dir/.ddev/config.yaml" ]; then
    old_sh() { (cd "$old_dir" && ddev exec -s web "$1"); }
    CRAWL_OLD_HOST="$(ddev_host "$old_dir")"
    CRAWL_OLD_BASE=http://localhost
else
    old_sh() { (cd "$old_dir" && env -i PATH="$PATH" HOME="$HOME" docker-compose exec -T -u "$MIGRATION_PHP_USER" "$CRAWL_OLD_SERVICE" sh -c "$1"); }
fi
if [ "$MIGRATION_ENV" = ddev ]; then
    CRAWL_NEW_HOST="$(ddev_host "$PROJECT_DIR")"
    CRAWL_NEW_BASE=http://localhost
fi
read -r new_host new_ip <<<"$(address new_sh "$CRAWL_NEW_HOST" "$CRAWL_NEW_BASE")"
read -r old_host old_ip <<<"$(address old_sh "$CRAWL_OLD_HOST" "$CRAWL_OLD_BASE")"
[ -n "$new_host" ] && [ -n "$old_host" ] || fail "could not read the host name of the sites (new: '$new_host', old: '$old_host')"

export BROWSER_DIR BROWSER_PAGES_MAX BROWSER_EXECUTABLE BROWSER_IGNORE_REQUESTS
export BROWSER_CRAWL="$crawl"
export BROWSER_PAGES_FILE="$MIGRATION_DIR/browser-pages.txt"
export BROWSER_NEW_URL="${BROWSER_NEW_URL:-http://$new_host}" BROWSER_NEW_IP="${BROWSER_NEW_IP-$new_ip}"
export BROWSER_OLD_URL="${BROWSER_OLD_URL:-http://$old_host}" BROWSER_OLD_IP="${BROWSER_OLD_IP-$old_ip}"
step "Browser pass: new $BROWSER_NEW_URL ($BROWSER_NEW_IP), old $BROWSER_OLD_URL ($BROWSER_OLD_IP)"
node "$(dirname "$0")/browser-check.cjs"
