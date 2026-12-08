# week04-relay

A zero-dependency Node.js service used for every networking exercise this week. One image plays both
roles: a **backend** (answer `/whoami`) and a **client** (call another service through `/upstream` and
report exactly how the call went).

```bash
docker build -t week04-relay:1.0 .
```

## Configuration

| Variable | Default | Meaning |
| --- | --- | --- |
| `PORT` | `8080` | Port the server listens on **inside** the container |
| `BIND_HOST` | `0.0.0.0` | Address to bind. `127.0.0.1` makes the service unreachable from other containers (exercise 2) |
| `SERVICE_NAME` | container hostname | Name reported in responses and logs |
| `UPSTREAM_URL` | unset | `http://` URL that `/upstream` calls. Fixed at startup |
| `UPSTREAM_TIMEOUT_MS` | `3000` | Connect and response timeout for the upstream call |
| `UPSTREAM_KEEPALIVE` | `true` | Reuse connections to the upstream. `false` opens a new connection per call (exercise 1) |

## Endpoints

| Endpoint | Returns |
| --- | --- |
| `GET /health` | `{"status":"ok"}` |
| `GET /whoami` | Service name, hostname, bind address, IPv4 interfaces, `/etc/resolv.conf`, and the caller's IP (`calledBy`) |
| `GET /upstream` | The result of calling `UPSTREAM_URL`: `200` on success, `502` on failure, `504` on timeout |
| `GET /dns` | Every IPv4 address the upstream hostname resolves to |

A failed `/upstream` call tells you **which phase** failed, which is most of a network diagnosis:

```json
{
  "ok": false,
  "phase": "dns",
  "errorCode": "EAI_AGAIN",
  "hint": "DNS lookup could not complete. ...",
  "resolvedAddress": null,
  "latencyMs": 5005
}
```

| `phase` | Means | Typical codes |
| --- | --- | --- |
| `dns` | The name never became an IP | `ENOTFOUND`, `EAI_AGAIN` |
| `connect` | Had an IP, could not open a TCP connection | `ECONNREFUSED`, `ETIMEDOUT`, `ENETUNREACH`, `EHOSTUNREACH` |
| `response` | Connected, but no complete HTTP response | `ETIMEDOUT`, `ECONNRESET` |

`latencyMs` matters as much as the code: a refusal arrives in milliseconds, a dropped packet takes the
whole timeout.

## Design notes

- **No SSRF.** The upstream comes only from `UPSTREAM_URL` at startup and is never taken from the
  request, so the service cannot be used to probe arbitrary addresses. Only `http://` is accepted, and
  only `GET` requests are served.
- **IPv4 lookups only.** DNS is resolved with `family: 4` so the reported address is unambiguous across
  platforms. Week 04 does not cover IPv6 container networking.
- **Runs as `node`** (UID 1000), with no npm dependencies, so the image is small and has nothing to
  audit beyond the Node.js base image.
