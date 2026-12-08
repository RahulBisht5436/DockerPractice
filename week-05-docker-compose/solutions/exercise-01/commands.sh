#!/usr/bin/env bash
# Exercise 1 - translate the manual stack into Compose, and prove the two are equivalent
set -euo pipefail
export MSYS_NO_PATHCONV=1
export PGPASSWORD="${PGPASSWORD:-change-me-local-only}"   # local practice value; never a real credential
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"   # C:/... under Git Bash, for docker.exe
MANUAL="$HERE/../../exercises/01-translate/manual-stack.sh"
OUT="${TMPDIR:-/tmp}/w5-ex1"; mkdir -p "$OUT"

cd "$HERE"
docker compose down -v >/dev/null 2>&1 || true
"$MANUAL" purge

# One normalised line per container: image, command, restart policy, ports, healthcheck, mounts, networks, env.
# Names and network prefixes are stripped so only real differences remain; passwords are masked.
summary() {
  local c=$1
  docker inspect -f '{{.Config.Image}} | cmd={{json .Config.Cmd}} | restart={{.HostConfig.RestartPolicy.Name}} | ports={{json .HostConfig.PortBindings}} | health={{if .Config.Healthcheck}}{{json .Config.Healthcheck.Test}}{{end}} | mounts={{range .Mounts}}{{.Destination}} {{end}}| nets={{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$c" \
    | sed -E 's/w5m-//g; s/week05-translate_//g'
  docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$c" \
    | grep -E '^(PG|REDIS|SERVICE|WORK|POSTGRES)' | sort | tr '\n' ' ' | sed -E 's/(PASSWORD=)[^ ]*/\1***/g'
  echo
}

# 1. The manual stack
"$MANUAL" up
for s in db redis api worker; do echo "== $s"; summary "w5m-$s"; done > "$OUT/manual.txt"
curl -s http://127.0.0.1:18510/ready; echo
"$MANUAL" purge

# 2. The Compose stack
docker compose config --quiet && echo "compose.yaml is valid"
docker compose up -d --wait >/dev/null 2>&1
for s in db redis api worker; do echo "== $s"; summary "week05-translate-$s-1"; done > "$OUT/compose.txt"
curl -s http://127.0.0.1:18510/ready; echo

# 3. The differences that remain
echo "--- diff manual compose"
diff "$OUT/manual.txt" "$OUT/compose.txt" || true

# 4. What Compose added that the script never had
docker inspect -f '{{range $k, $v := .Config.Labels}}{{$k}}={{$v}}{{println}}{{end}}' week05-translate-api-1 | grep com.docker.compose | sort | head -8
docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}}: {{$v.Aliases}}{{println}}{{end}}' week05-translate-api-1

docker compose down -v >/dev/null 2>&1
