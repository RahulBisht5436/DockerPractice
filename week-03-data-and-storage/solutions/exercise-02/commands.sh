#!/usr/bin/env bash
# Exercise 2 - three ways to lose a Postgres database, and Postgres 18's new layout
set -euo pipefail
export MSYS_NO_PATHCONV=1   # Git Bash on Windows: stop it rewriting container paths
docker rm -f -v pg pg18 >/dev/null 2>&1 || true; docker network rm w3net >/dev/null 2>&1 || true

wait_pg() { for _ in $(seq 1 30); do docker exec "$1" pg_isready -U postgres -q 2>/dev/null && sleep 1 && return; sleep 1; done; }

# --- Part A: no -v, so the image's VOLUME creates an anonymous volume ---
docker run -d --name pg -e POSTGRES_PASSWORD=first-pass postgres:16-alpine >/dev/null; wait_pg pg
docker exec pg psql -U postgres -qc "CREATE TABLE orders(id int); INSERT INTO orders VALUES (1),(2),(3);"
docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}} -> {{.Destination}}{{end}}' pg
#   volume 22a6c72f...  -> /var/lib/postgresql/data
ORPHAN=$(docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' pg)
docker rm -f pg >/dev/null                      # no -v: the anonymous volume is left behind
docker run -d --name pg -e POSTGRES_PASSWORD=first-pass postgres:16-alpine >/dev/null; wait_pg pg
docker exec pg psql -U postgres -tAc "SELECT count(*) FROM orders" || true
#   ERROR:  relation "orders" does not exist
docker volume ls -q -f dangling=true | grep "$ORPHAN"   # the original data, orphaned
docker rm -f -v pg >/dev/null                   # -v removes THIS container's anonymous volume
docker volume rm "$ORPHAN" >/dev/null           # and the orphan from the first run, by exact ID

# --- Part B: init variables only apply to an EMPTY data directory ---
docker volume create --label course=docker-practice pgdata >/dev/null
docker run -d --name pg -e POSTGRES_PASSWORD=first-pass \
  -v pgdata:/var/lib/postgresql/data postgres:16-alpine >/dev/null; wait_pg pg
docker exec pg psql -U postgres -qc "CREATE TABLE orders(id int); INSERT INTO orders VALUES (1),(2),(3);"
docker rm -f pg >/dev/null

docker network create w3net >/dev/null
docker run -d --name pg --network w3net -e POSTGRES_PASSWORD=second-pass \
  -v pgdata:/var/lib/postgresql/data postgres:16-alpine >/dev/null; wait_pg pg
docker logs pg 2>&1 | grep "Skipping initialization"
#   PostgreSQL Database directory appears to contain a database; Skipping initialization
docker exec pg psql -U postgres -tAc "SELECT count(*) FROM orders"   # 3: data persisted

docker run --rm --network w3net -e PGPASSWORD=second-pass postgres:16-alpine \
  psql -h pg -U postgres -tAc "select 'ok'" || true
#   FATAL:  password authentication failed for user "postgres"
docker run --rm --network w3net -e PGPASSWORD=first-pass postgres:16-alpine \
  psql -h pg -U postgres -tAc "select 'ok'"
#   ok
# The correct way to change it:
#   docker exec pg psql -U postgres -c "ALTER USER postgres PASSWORD 'second-pass';"
docker rm -f pg >/dev/null
docker network rm w3net >/dev/null

# --- Part C: a typo in the mount path ---
docker volume create --label course=docker-practice pgwrong >/dev/null
docker run -d --name pg -e POSTGRES_PASSWORD=x -v pgwrong:/var/lib/postgres postgres:16-alpine >/dev/null; wait_pg pg
docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}} -> {{.Destination}}{{println}}{{end}}' pg
#   volume pgwrong          -> /var/lib/postgres            <- yours, and useless
#   volume 2cc8dc57...      -> /var/lib/postgresql/data     <- where the database actually is
docker run --rm -v pgwrong:/v alpine:3.22 du -sh /v          # 4.0K: empty
docker rm -f -v pg >/dev/null
docker volume rm pgwrong >/dev/null

# --- Part D: Postgres 18 changed the layout ---
docker image inspect -f '{{json .Config.Volumes}}' postgres:16-alpine    # {"/var/lib/postgresql/data":{}}
docker image inspect -f '{{json .Config.Volumes}}' postgres:18-alpine    # {"/var/lib/postgresql":{}}
docker run --rm postgres:18-alpine printenv PGDATA                       # /var/lib/postgresql/18/docker

docker volume create --label course=docker-practice pg18old >/dev/null
docker run -d --name pg18 -e POSTGRES_PASSWORD=x -v pg18old:/var/lib/postgresql/data postgres:18-alpine >/dev/null
sleep 6
docker ps -a --filter name=pg18 --format '{{.Status}}'      # Exited (1)
docker logs pg18 2>&1 | tail -n 12
docker rm -f -v pg18 >/dev/null
docker volume rm pg18old >/dev/null

# pgdata is kept on purpose: exercise 5 dumps it.
