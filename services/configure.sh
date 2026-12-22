#!/bin/bash
# Copy the migration/ template of this package to the project root (once).

set -euo pipefail

TM_MIGRATION_DIR="vendor/toumoro/tm-migration"
DEST_DIR="."

if [ ! -d "${DEST_DIR}/migration" ]; then
    mkdir -p "${DEST_DIR}/migration"
    cp -rp "${TM_MIGRATION_DIR}/migration/." "${DEST_DIR}/migration/"
    chmod +x "${DEST_DIR}"/migration/*.sh "${DEST_DIR}"/migration/tools/*.sh "${DEST_DIR}"/migration/tools/*.py
    echo "Migration folder copied to ${DEST_DIR}/migration/"
    echo "Next: read ${TM_MIGRATION_DIR}/MIGRATION.md, then fill migration/config.sh"
    echo "(CRAWL_OLD_DIR, the old site's folder, is required)."
    echo "For AI agents, add this line to the project's CLAUDE.md or AGENTS.md:"
    echo "  Migration work: read ${TM_MIGRATION_DIR}/MIGRATION.md first and ask its questions before starting."
else
    echo "${DEST_DIR}/migration already exists: nothing copied."
fi
