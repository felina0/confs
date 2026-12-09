#!/usr/bin/env bash
set -euxo pipefail

DATE_RANGE=2026-01-01..2026-12-31
for autora in $AUTORAS; do
  gh search prs --author "$autora" --owner "$ORG" --created "$DATE_RANGE" \
    --limit 1000 --json repository --jq '.[].repository.name'
done | sort | uniq -c | sort -rn

for autora in $AUTORAS; do
  gh search prs --reviewed-by "$autora" --owner "$ORG" --created "$DATE_RANGE" \
    --limit 1000 --json url --jq '.[].url'
done | sort -u | grep -v -e '/powerflex_cloud_nexus_sites/' | cut -d/ -f5 | sort | uniq -c | sort -rn
