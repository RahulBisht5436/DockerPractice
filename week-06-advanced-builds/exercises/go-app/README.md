# go-app - week06-hello

A small Go HTTP service (standard library only, no dependencies) designed to expose the three things a
`scratch` image does not have.

| Endpoint | What it needs from the image | Returns |
| --- | --- | --- |
| `GET /` | Nothing; reports the user it runs as | Version, Go version, OS, architecture, UID, GID |
| `GET /time` | Time zone data | The current time in `TIME_ZONE` |
| `GET /fetch` | CA certificates | Status and latency of an HTTPS request to `FETCH_URL` |
| `GET /health` | Nothing | `{ "status": "ok" }` |

`/hello healthcheck` (the binary with the `healthcheck` argument) calls `/health` on localhost and exits
0 or 1, so a shell-less image can still have a `HEALTHCHECK`.

| Variable | Default | Meaning |
| --- | --- | --- |
| `PORT` | `8080` | Listen port |
| `TIME_ZONE` | `Asia/Kolkata` | Zone used by `/time` |
| `FETCH_URL` | `https://example.com/` | URL called by `/fetch` |

## Design notes

- **`FETCH_URL` is operator configuration, never request input.** An endpoint that fetched a URL taken
  from the request would let any caller make the server reach internal addresses, which is server-side
  request forgery (SSRF).
- The server sets read, write, idle and header timeouts, so slow clients cannot hold connections open
  indefinitely, and it shuts down gracefully on `SIGTERM`.
- `version` is set at build time with `-ldflags "-X main.version=..."`.

Run the tests with `go test ./...` (Go 1.26 or newer), or inside a container:

```bash
docker run --rm -v "$PWD:/src" -w /src golang:1.27 go test ./...
```
