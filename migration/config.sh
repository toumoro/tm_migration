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

# --- tools/crawl-compare.py --------------------------------------------------------------
# HTML comments that delimit the main content of a page. Only that part is compared, so that
# header and footer differences do not hide content differences.
# CRAWL_CONTENT_BEGIN=TYPO3SEARCH_begin
# CRAWL_CONTENT_END=TYPO3SEARCH_end
# Extra strings that mark a page as broken, separated by "|".
# CRAWL_ERROR_MARKERS='plugin.tt_news ERROR|has no rendering definition'
