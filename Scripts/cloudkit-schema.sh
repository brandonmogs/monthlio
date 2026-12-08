#!/bin/sh
# Compares the CloudKit schema in Development with Production, so the
# shipping checklist's "deploy Development to Production" step can be
# checked from the terminal instead of by eye in CloudKit Console.
#
# Needs Xcode (for cktool) and a saved CloudKit management token:
#   xcrun cktool save-token --type management
# (CloudKit Console > Settings > Tokens issues one.)
#
# Exit 0: the two environments match. Exit 1: they differ, or Production
# has no schema yet: deploy in CloudKit Console (Schema > Deploy Schema
# Changes...). Exit 2: an export failed (token, network, Xcode).
set -eu

TEAM="${CK_TEAM_ID:-Y5866VXSB9}"
CONTAINER="${CK_CONTAINER_ID:-iCloud.com.monthlio.app}"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

for environment in development production; do
    if ! xcrun cktool export-schema --team-id "$TEAM" --container-id "$CONTAINER" \
        --environment "$environment" --output-file "$dir/$environment.ckdb"; then
        echo "Couldn't export the $environment schema. Is a management token saved (xcrun cktool save-token --type management)?" >&2
        if [ "$environment" = production ]; then
            echo "A Production export that fails on a container Development can export usually means Production was never deployed." >&2
            exit 1
        fi
        exit 2
    fi
done

if diff -u "$dir/production.ckdb" "$dir/development.ckdb"; then
    echo "Production matches Development for $CONTAINER."
else
    echo "Production differs from Development (lines with + exist only in Development): deploy in CloudKit Console." >&2
    exit 1
fi
