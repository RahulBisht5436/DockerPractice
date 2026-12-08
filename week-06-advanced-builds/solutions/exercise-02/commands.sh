#!/usr/bin/env bash
# Exercise 2 - go to scratch: reproduce each failure, fix it, and measure what each fix costs in bytes.
# Needs internet access for /fetch (it calls https://example.com/).
set -euo pipefail
export MSYS_NO_PATHCONV=1
HERE="$(cd "$(dirname "$0")" && { pwd -W 2>/dev/null || pwd; })"   # C:/... under Git Bash, for docker.exe
EX="$HERE/../../exercises"
APP="$EX/go-app"
PORT=18620
NAME=w6-hello

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1 || true; }
trap cleanup EXIT
size() { docker image inspect "$1" --format '{{.Size}}' | awk '{ printf "%.2f MB", $1 / 1000000 }'; }
build_stdin() { docker build -q -t "$1" -f - "$APP" >/dev/null; }   # Dockerfile on stdin
probe() {
  cleanup
  docker run -d --name "$NAME" -p "127.0.0.1:$PORT:8080" "$1" >/dev/null
  for _ in $(seq 1 50); do curl -sf -m 1 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && break; sleep 0.1; done
  for path in / /time /fetch; do echo "  GET $path -> $(curl -s -m 8 "http://127.0.0.1:$PORT$path")"; done
}

echo "== 1. the starter =="
docker build -q -t week06-hello:broken -f "$EX/02-scratch/Dockerfile" "$APP" >/dev/null
docker run --rm week06-hello:broken 2>&1 | head -1 || true
docker build -q --target build -t week06-hello:buildstage -f "$EX/02-scratch/Dockerfile" "$APP" >/dev/null
echo "ldd on the binary in the build stage:"
docker run --rm week06-hello:buildstage ldd /out/hello | sed 's/^/  /'
echo "CGO_ENABLED in golang:1.27: $(docker run --rm golang:1.27 go env CGO_ENABLED)"

echo "== 2. CGO_ENABLED=0 =="
build_stdin week06-hello:static <<'EOF'
FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod *.go ./
RUN CGO_ENABLED=0 go build -o /out/hello .
FROM scratch
COPY --from=build /out/hello /hello
ENTRYPOINT ["/hello"]
EOF
probe week06-hello:static

echo "== 3. + CA certificates =="
build_stdin week06-hello:certs <<'EOF'
FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod *.go ./
RUN CGO_ENABLED=0 go build -o /out/hello .
FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /out/hello /hello
ENTRYPOINT ["/hello"]
EOF
probe week06-hello:certs

echo "== 4a. + time zones, embedded with -tags timetzdata =="
build_stdin week06-hello:tz-embed <<'EOF'
FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod *.go ./
RUN CGO_ENABLED=0 go build -tags timetzdata -o /out/hello .
FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /out/hello /hello
ENTRYPOINT ["/hello"]
EOF
probe week06-hello:tz-embed

echo "== 4b. + time zones, copied from the build stage =="
build_stdin week06-hello:tz-copy <<'EOF'
FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod *.go ./
RUN CGO_ENABLED=0 go build -o /out/hello .
FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /usr/share/zoneinfo /usr/share/zoneinfo
COPY --from=build /out/hello /hello
ENTRYPOINT ["/hello"]
EOF
echo "  GET /time -> $(probe week06-hello:tz-copy | grep 'GET /time' | sed 's/.*-> //')"

echo "== 5. the solution: non-root, healthcheck, stripped =="
docker build -q -t week06-hello:scratch -f "$HERE/Dockerfile" "$APP" >/dev/null
probe week06-hello:scratch
for _ in $(seq 1 30); do [ "$(docker inspect -f '{{.State.Health.Status}}' "$NAME")" = healthy ] && break; sleep 1; done
echo "  health: $(docker inspect -f '{{.State.Health.Status}}' "$NAME")"
echo "  shell in the image: $(docker exec "$NAME" sh -c true 2>&1 | head -1 || true)"

echo "== 6. the same app on distroless static =="
build_stdin week06-hello:distroless <<'EOF'
FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod *.go ./
RUN CGO_ENABLED=0 go build -trimpath -ldflags "-s -w" -o /out/hello .
FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/hello /hello
ENTRYPOINT ["/hello"]
EOF
probe week06-hello:distroless

echo "== sizes =="
for t in broken static certs tz-embed tz-copy scratch distroless; do
  printf '  %-22s %s\n' "week06-hello:$t" "$(size week06-hello:$t)"
done
printf '  %-22s %s\n' "golang:1.27 (builder)" "$(size golang:1.27)"
