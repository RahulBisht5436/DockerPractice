#!/usr/bin/env bash
# Exercise 3 - configuration: interpolation versus container variables, precedence, override files,
# required variables, profiles
set -euo pipefail
export MSYS_NO_PATHCONV=1
EX="$(cd "$(dirname "$0")/../../exercises/03-config" && { pwd -W 2>/dev/null || pwd; })"
cd "$EX"
cp .env.example .env
unset GREETING APP_ENV LOG_LEVEL 2>/dev/null || true

docker build -q -t week05-jobs:1.0 ../app >/dev/null
# Print only the fields under test from the app's own view of its configuration.
probe() { "$@" run --rm --no-deps --quiet-build api node src/print-config.js 2>/dev/null \
  | sed -E 's/.*"appEnv":"([^"]*)","logLevel":"([^"]*)","greeting":"([^"]*)".*"nodeEnv":"?([^",}]*)"?.*/APP_ENV=\1  LOG_LEVEL=\2  GREETING="\3"  NODE_ENV=\4/'; }

echo "1. defaults (compose.yaml + compose.override.yaml + .env + defaults.env):"
echo "   $(probe docker compose)"

echo "2. shell variable beats .env for interpolation:"
echo "   $(GREETING='hello from the shell' probe docker compose)"

echo "3. run -e beats everything:"
echo "   $(docker compose run --rm --no-deps --quiet-build -e GREETING='hello from run -e' api node src/print-config.js 2>/dev/null | grep -o '"greeting":"[^"]*"')"

echo "4. explicit -f files: no automatic override, CI values instead:"
echo "   $(probe docker compose -f compose.yaml -f compose.ci.yaml)"
echo "   ports in CI config: [$(docker compose -f compose.yaml -f compose.ci.yaml config --format json | grep -o '"ports":[^]]*]' || true)]"
echo "   ports in dev config: $(docker compose config --format json | grep -o '"published": *"[0-9]*"' | head -1)"

echo "5. a variable set only in .env does not reach the container unless compose.yaml uses it:"
echo "EXTRA_ONLY_IN_DOTENV=surprise" >> .env
echo "   EXTRA_ONLY_IN_DOTENV in container: [$(docker compose run --rm --no-deps --quiet-build api printenv EXTRA_ONLY_IN_DOTENV 2>/dev/null || true)]"
cp .env.example .env

echo "6. required variable missing:"
mv .env .env.off
{ docker compose config 2>&1 || true; } | tail -1 | sed 's/^/   /'
mv .env.off .env

echo "7. which services exist without and with the tools profile:"
echo "   default:        $(docker compose config --services | sort | tr '\n' ' ')"
echo "   --profile tools: $(docker compose --profile tools config --services | sort | tr '\n' ' ')"

echo "8. what 'docker compose config' and 'docker inspect' reveal:"
docker compose config | grep -m1 'PGPASSWORD' | sed 's/^/   /'
docker compose up -d --wait >/dev/null 2>&1
docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$(docker compose ps -q api)" | grep PGPASSWORD | sed 's/^/   inspect: /'

docker compose down -v >/dev/null 2>&1
rm -f .env
