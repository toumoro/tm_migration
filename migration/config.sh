#!/usr/bin/env bash
# Per-project settings of the migration scripts. Sourced by lib.sh; every value has a default
# there, so only set what differs. Keep this file in the project repository.

# --- Environment -------------------------------------------------------------------------
# Docker Compose service names, user and project root inside the PHP container.
# MIGRATION_PHP_SERVICE=php-fpm
# MIGRATION_DB_SERVICE=db
# MIGRATION_PHP_USER=www-data
# MIGRATION_PHP_WORKDIR=/var/www
# Database credentials are read from .env (MYSQL_DATABASE, MYSQL_USER, MYSQL_PASSWORD,
# MYSQL_ROOT_PASSWORD) under Docker Compose, and are DDEV's own under DDEV.

# --- Files and anonymised dump (checked by checklist.sh) ----------------------------------
# How the new site gets the old site's files in development. REQUIRED, to be asked:
#   filefill = placeholder files generated on demand (the filefill extension, require-dev)
#   real     = the real files are copied to public/fileadmin
MIGRATION_FILES=

# Where tools/anonymize-dump.sh writes the anonymised dump.
# MIGRATION_ANONYMIZED_DUMP=latest_anonymized.sql

# --- run.sh ------------------------------------------------------------------------------
# Upgrade wizards to run by identifier after "tmupgrade:run -n", for wizards outside the range
# set by tm_migration.upgradeWizards.fromVersion. Example: the TYPO3 8.7 row updater, which
# converts the old <link> rich-text syntax when the content predates TYPO3 8.
# MIGRATION_EXTRA_WIZARDS=(databaseRowsUpdateWizard87)
MIGRATION_EXTRA_WIZARDS=()

# TYPO3 console commands to run after the SQL scripts of after-wizards/, one per element.
# MIGRATION_POST_COMMANDS=("container:integrity" "container:sorting")
MIGRATION_POST_COMMANDS=()

# 1 = "composer require toumoro/tm-migration" first and "composer remove" it at the end, for
# projects that do not keep the package installed.
# MIGRATION_MANAGE_PACKAGE=0

# --- tools/crawl.sh ----------------------------------------------------------------------
# Root page of the tree to compare. Both settings keep a value given on the command line, so a
# project with several sites runs the crawl once per site:
#   CRAWL_ROOT_PAGE=25 CRAWL_LANGUAGES="0:/intranet" migration/tools/crawl.sh var/crawl/run1-intranet
: "${CRAWL_ROOT_PAGE:=1}"

# Languages to compare: "<language uid>:<URL prefix on the new site>", space separated.
: "${CRAWL_LANGUAGES:=0:}"
# : "${CRAWL_LANGUAGES:=0: 1:/en}"

# Old site: a DDEV or Docker Compose project checked out on this machine, fetched from inside
# its web container. It is a DDEV project when the folder has a .ddev/config.yaml.
# REQUIRED, and to be given by the person responsible for the project: rehearse.sh and
# tools/crawl.sh refuse to run while it is empty. An agent must ask for it, not guess it.
CRAWL_OLD_DIR=
# Path of a page on the old site: first %s is the page uid, second the language uid.
# CRAWL_OLD_PATH='/index.php?id=%s&L=%s'
# uid (default): fetch the old site by page uid, with CRAWL_OLD_PATH. Works on any version.
# slug: fetch it by the same path as the new site. Needs slugs on the old site (TYPO3 9.5+)
# and the same language prefixes. A page whose URL changed then shows as a status difference.
# CRAWL_OLD_BY=uid
# Old site under Docker Compose: service to run curl in, URL of its web server as seen from that
# service, and Host header (single quotes: it is expanded inside the container).
# CRAWL_OLD_SERVICE=web
# CRAWL_OLD_BASE=http://localhost
# CRAWL_OLD_HOST='$TM_BASE_DOMAIN'

# New site under Docker Compose: URL of the web server as seen from the PHP container, and the
# Host header to send (single quotes: it is expanded inside the container).
# CRAWL_NEW_BASE=http://apache
# CRAWL_NEW_HOST='$TM_BASE_DOMAIN'

# Second pass: follow a bounded sample of the links with parameters found in the pages (a news
# item, an archive, a category), to compare the views of a plugin that no page stands for.
# One hop only, and the list is fixed before it is downloaded: see tools/crawl-harvest.py.
# URLs that no link leads to (a feed, a search with a query, a 404) go in migration/crawl-urls.txt.
# Forms to submit on both sites (a search, a filter, a calendar) go in migration/crawl-forms.txt.
# CRAWL_FOLLOW=1
# Links kept per shape (plugin + parameter names), per plugin, and in all.
# CRAWL_FOLLOW_PER_SHAPE=5
# CRAWL_FOLLOW_PER_PLUGIN=30
# CRAWL_FOLLOW_MAX=300
# Regular expression on parameter names: a link that carries one is never followed. Keep search,
# facets and anything that writes or logs in out of the crawl.
# CRAWL_FOLLOW_DENY='^(tx_solr|tx_indexedsearch|tx_kesearch|q$|eID$|logintype$|no_cache$|tx_felogin|token$|__)'
# Hosts whose absolute links count as internal (relative links always do), space separated.
# CRAWL_FOLLOW_HOSTS='www.example.org'
# 0 = do not flush the caches of the new site before the crawl (cached pages are not rendered,
# so their errors do not reach the log).
# CRAWL_FLUSH_CACHE=1
# Scripts, stylesheets and images of the new site requested once each, at most.
# CRAWL_ASSETS_MAX=1500

# --- tools/crawl-compare.py --------------------------------------------------------------
# HTML comments that delimit the main content of a page. Only that part is compared, so that
# header and footer differences do not hide content differences.
# CRAWL_CONTENT_BEGIN=TYPO3SEARCH_begin
# CRAWL_CONTENT_END=TYPO3SEARCH_end
# Extra strings that mark a page as broken, separated by "|".
# CRAWL_ERROR_MARKERS='plugin.tt_news ERROR|has no rendering definition'

# --- Browser pass (tools/browser-check.sh) ---------------------------------------------------
# Folder holding node_modules/playwright-core, installed once outside the project.
# BROWSER_DIR="$HOME/.cache/tm-migration-browser"
# Number of pages loaded in the browser on each site.
# BROWSER_PAGES_MAX=40
# Requests whose failure is not reported (regular expression). The default leaves out the
# files, which placeholders make differ.
# BROWSER_IGNORE_REQUESTS='fileadmin/|_processed_/'
# Only when the sites cannot be reached at the address of their container (Docker Desktop on
# macOS or Windows): the URL the browser opens, and an empty address.
# BROWSER_NEW_URL=https://new.example.test  BROWSER_NEW_IP=
# BROWSER_OLD_URL=https://old.example.test  BROWSER_OLD_IP=
