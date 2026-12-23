#!/usr/bin/env bash
# Usage: SUPABASE_ACCESS_TOKEN=… ./deploy.sh <project-ref> [schema|function]
# "schema" applies sql/0001_forecast.sql once; "function" (default) publishes forecast-api.
set -euo pipefail
cd "$(dirname "$0")"; ref="${1:?project ref}"; api="https://api.supabase.com/v1/projects/$ref"; auth=(-H "Authorization: Bearer ${SUPABASE_ACCESS_TOKEN:?}")
if [ "${2:-function}" = schema ]; then
  python3 -c 'import json;print(json.dumps({"name":"forecast_initial","query":open("sql/0001_forecast.sql").read()}))' |
    curl -sS --fail-with-body "${auth[@]}" -H 'Content-Type: application/json' --data-binary @- "$api/database/migrations"
else
  curl -sS --fail-with-body "${auth[@]}" "$api/functions/deploy?slug=forecast-api" \
    -F 'metadata={"name":"forecast-api","entrypoint_path":"index.ts","verify_jwt":false};type=application/json' \
    -F "file=@forecast-api/index.ts;type=application/typescript" -F "file=@forecast-api/trends.ts;type=application/typescript"
fi
echo
