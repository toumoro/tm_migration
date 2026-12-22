#!/usr/bin/env bash
##
# Anonymise a dump locally with the tool of the "Export/Import Database to S3" workflow
# (toumoro/tm-workflows, action anonymize-database), with the same rules as the workflow:
# the common rules of tm-workflows, then the project's .github/anonymize.yml.
#
#   migration/tools/anonymize-dump.sh <dump.sql|dump.sql.gz> [output.sql]
#
# Needs: docker, python3 with PyYAML, gh logged in to an account that can read
# toumoro/tm-workflows. It starts a throwaway MySQL container, imports the dump into it,
# applies the rules and exports the result. A table without a rule stops the run and is
# listed: classify it in .github/anonymize.yml.
# Variables: TM_WORKFLOWS_REF (default v1), MYSQL_IMAGE (default mysql:8.0, as the workflow),
# ANONYMIZE_CORE_RULES (default typo3-core).
##
set -euo pipefail

dump="${1:?usage: $0 <dump.sql|dump.sql.gz> [output.sql]}"
output="${2:-latest_anonymized.sql}"
ref="${TM_WORKFLOWS_REF:-v1}"
image="${MYSQL_IMAGE:-mysql:8.0}"
core="${ANONYMIZE_CORE_RULES:-typo3-core}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
[[ "$core" =~ ^[A-Za-z0-9_-]+$ ]] || { echo "Unexpected ANONYMIZE_CORE_RULES: $core" >&2; exit 1; }

tool="$(mktemp -d)"
trap 'rm -rf "$tool"' EXIT
mkdir "$tool/rules"
for file in anonymize.py "rules/$core.yml"; do
    gh api "repos/toumoro/tm-workflows/contents/actions/anonymize-database/$file?ref=$ref" --jq .content \
        | base64 -d > "$tool/$file"
done

python3 -I "$tool/anonymize.py" \
    --dump "$dump" \
    --output "$output" \
    --core-rules "$tool/rules/$core.yml" \
    --project-rules "$root/.github/anonymize.yml" \
    --mysql-image "$image" \
    --verbose-errors
