# Starter application - Week 03

A small notes API whose only job is to write to disk, so that every storage decision this week has a
visible consequence. It has one runtime dependency (`pino`, for structured logs) so that the
`node_modules` shadowing bug in exercise 3 is real.

## What is here

| File | Purpose |
| --- | --- |
| `server.js` | The API. Stores notes as JSON lines in `$DATA_DIR/notes.jsonl` |
| `package.json` / `package-lock.json` | One dependency, locked, so `npm ci` is deterministic |
| `Dockerfile` | Complete and correct. Prepares `/data` for the non-root `node` user and seeds a file in it |
| `.dockerignore` | Keeps `node_modules`, local data and backups out of the build context |

Unlike Week 02, the Dockerfile is provided finished. This week is about what happens **at run time**,
and the Dockerfile's handling of `/data` is something you will explain, not write.

## Endpoints

| Route | Response |
| --- | --- |
| `GET /health` | `200 {"status":"ok"}` if `DATA_DIR` is writable, otherwise `503` with the error code (`EACCES`, `EROFS`, ...) |
| `GET /info` | hostname, UID/GID, `DATA_DIR`, whether it is writable, and whether the image's seed file is visible |
| `GET /notes` | `{"count": N, "skippedLines": 0, "notes": [...]}` |
| `POST /notes` | body `{"text": "..."}`, 1 to 500 characters; returns `201` with the stored note |

The API returns filesystem error codes in its responses on purpose, because diagnosing them is the
exercise. A production service would log the detail and return a generic error.

## Configuration

| Variable | Default | Notes |
| --- | --- | --- |
| `DATA_DIR` | `/data` | Where notes are written. Exercise 4 points it at a path the image did not prepare |
| `PORT` | `3000` | |
| `BIND_HOST` | `0.0.0.0` | |
| `LOG_LEVEL` | `info` | |

## Design notes worth reading

- **Appends are serialised** through a promise queue, so concurrent requests cannot interleave partial
  lines in the file.
- **A torn last line is tolerated.** If the process is killed mid-write, the next read skips the
  unparseable line and reports it in `skippedLines` instead of failing the whole read. This is a tiny
  version of the crash-consistency problem that makes file copies of live databases unsafe (concepts
  section 11).
- **The health check is deliberately shallow**: it tests whether a new file can be created in
  `DATA_DIR`, not whether the existing `notes.jsonl` is writable. Exercise 5 Part C exploits that gap.

## Testing it quickly

```bash
docker build -t week03-notes:1.0 .
docker run --rm -d --name notes -p 3000:3000 week03-notes:1.0
curl -s localhost:3000/info
docker rm -f notes
```
