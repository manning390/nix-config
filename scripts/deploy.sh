#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
    echo "Usage: $0 <hostname> [deploy-options...]" >&2
    exit 2
fi

host="$1"
shift

if [[ ! "$host" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]]; then
    echo "Invalid hostname: $host" >&2
    exit 2
fi

# Keep stdin available for deployment/sudo prompts. Build JSON from local or
# remote-store builds reaches nom unchanged; other deployment output passes through.
deploy ".#$host" --no-progress --no-demarcate-output "$@" -- \
    --log-format internal-json -v 2>&1 | nom --json
