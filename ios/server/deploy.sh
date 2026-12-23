#!/usr/bin/env bash
# Usage: SUPABASE_ACCESS_TOKEN=… ./deploy.sh <project-ref> [schema [file] | function]
# "schema" applies one file from sql/ (default 0001_forecast.sql), once each and in order; "function" (default) publishes forecast-api.
set -euo pipefail
cd "$(dirname "$0")"; ref="${1:?project ref}"; api="https://api.supabase.com/v1/projects/$ref"; auth=(-H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN:?}")
if [ "${2:-function}" = schema ]; then
  python3 -c 'import json,sys;print(json.dumps({"name":sys.argv[1][5:-4],"query":open("sql/"+sys.argv[1]).read()}))' "${3:-0001_forecast.sql}" |
    curl -sS --fail-with-body "${auth[@]}" -H 'Content-Type: application/json' --data-binary @- "$api/database/migrations"
else
  curl -sS --fail-with-body "${auth[@]}" "$api/functions/deploy?slug=forecast-api" \
    -F 'metadata={"name":"forecast-api","entrypoint_path":"index.ts","verify_jwt":false};type=application/json' \
    -F "file=@forecast-api/index.ts;type=application/typescript" -F "file=@forecast-api/trends.ts;type=application/typescript"
fi
echo
