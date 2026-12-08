# Exercise 2 - Explanation

## The full run

```
== 1. the starter ==
exec /hello: no such file or directory
ldd on the binary in the build stage:
  	linux-vdso.so.1 (0x000076d0608c3000)
  	libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6 (0x000076d0606c4000)
  	/lib64/ld-linux-x86-64.so.2 (0x000076d0608c5000)
CGO_ENABLED in golang:1.27: 1
== 2. CGO_ENABLED=0 ==
  GET / -> {"arch":"amd64","gid":0,"goVersion":"go1.27.4","os":"linux","service":"week06-hello","uid":0,"version":"dev"}
  GET /time -> {"error":"unknown time zone Asia/Kolkata","zone":"Asia/Kolkata"}
  GET /fetch -> {"error":"Get \"https://example.com/\": tls: failed to verify certificate: x509: certificate signed by unknown authority","url":"https://example.com/"}
== 3. + CA certificates ==
  GET /fetch -> {"ms":32,"status":200,"url":"https://example.com/"}
== 4a. + time zones, embedded with -tags timetzdata ==
  GET /time -> {"local":"2026-12-08T18:48:11+05:30","zone":"Asia/Kolkata"}
== 4b. + time zones, copied from the build stage ==
  GET /time -> {"local":"2026-12-08T18:48:15+05:30","zone":"Asia/Kolkata"}
== 5. the solution: non-root, healthcheck, stripped ==
  GET / -> {"arch":"amd64","gid":65532,"goVersion":"go1.27.4","os":"linux","service":"week06-hello","uid":65532,"version":"dev"}
  health: healthy
  shell in the image: OCI runtime exec failed: exec failed: unable to start container process: exec: "sh": executable file not found in $PATH
== 6. the same app on distroless static ==
  GET / -> {"arch":"amd64","gid":65532,...,"uid":65532,...}
== sizes ==
  week06-hello:broken    6.11 MB
  week06-hello:static    6.07 MB
  week06-hello:certs     6.20 MB
  week06-hello:tz-embed  6.29 MB
  week06-hello:tz-copy   6.38 MB
  week06-hello:scratch   3.35 MB
  week06-hello:distroless 3.84 MB
  golang:1.27 (builder)  316.64 MB
```

## The four root causes

**1. `exec /hello: no such file or directory`.** The binary is dynamically linked against glibc, and
`scratch` contains no dynamic loader (`/lib64/ld-linux-x86-64.so.2`) and no `libc.so.6`; the "file not
found" is the loader named in the binary's header, not `/hello` itself. The `golang:1.27` image has a C
compiler, so `CGO_ENABLED` defaults to `1`, and the `net` package then uses the system's C resolver and
links libc. **Fix**: `CGO_ENABLED=0`, which makes Go use its own resolver and produce a fully static
binary. (On `golang:*-alpine` images there is no C compiler, so cgo is off by default, which is why the
same Dockerfile "works on Alpine".)

**2. `x509: certificate signed by unknown authority`.** TLS verification needs a bundle of trusted
root certificates, which Go looks for at standard paths such as `/etc/ssl/certs/ca-certificates.crt`.
`scratch` has none, so no server certificate can be verified. **Fix**: copy the bundle from the build
stage. Do **not** "fix" it with `InsecureSkipVerify`: that turns off the protection TLS exists to provide.

**3. `unknown time zone Asia/Kolkata`.** `time.LoadLocation` reads the IANA time zone database from
`/usr/share/zoneinfo`, which `scratch` does not have. UTC works without it, which is why this failure often
survives testing. **Fix, either**: `-tags timetzdata` (or `import _ "time/tzdata"`), which embeds the
database in the binary, or copying `/usr/share/zoneinfo` from the build stage. Measured: embedding added
0.09 MB compressed, copying added 0.18 MB. Embedding also means the binary carries its own database
version, which is good for reproducibility and bad if a zone changes and you do not rebuild.

**4. `uid: 0`.** With no `USER`, the process runs as root. **Fix**: `USER 65532:65532`. It must be
numeric, because `scratch` has no `/etc/passwd` to translate a name. 65532 is the conventional "nonroot"
UID that distroless uses; any UID that owns no files on the host works.

## Healthcheck without a shell

`HEALTHCHECK CMD curl ...` and `wget` need tools that `scratch` does not have, and the shell form
(`HEALTHCHECK CMD something`) needs `/bin/sh`. The solution uses the exec form with the binary itself:
`HEALTHCHECK CMD ["/hello", "healthcheck"]`, which makes a request to its own `/health` and sets the exit
code. The same pattern works for any compiled language.

## Sizes

- The starter (dynamic, unstripped) and the static binary are both about 6.1 MB compressed.
- `-trimpath -ldflags "-s -w"` removed the symbol table and DWARF debug data: **3.35 MB**, about half.
  The trade-off is that stack traces still have function names (Go keeps those for its runtime), but
  debuggers such as Delve have less to work with. Keep an unstripped build for debugging if you need one.
- Against the 316.64 MB builder image, the final image is about **1 %** of the size, and contains exactly
  two files plus the CA bundle. This is where multi-stage builds pay off.

## Distroless static

`gcr.io/distroless/static-debian12:nonroot` already contains CA certificates, time zone data, an
`/etc/passwd` with a `nonroot` user, and `/tmp`, and it runs as UID 65532 by default: every fix in this
exercise, maintained by someone else, for 0.5 MB more. **Use distroless static by default for static
binaries**, and reach for `scratch` when you need to know every byte in the image. The exercise exists so
that you know what distroless is doing for you.

## What else scratch lacks (not exercised here)

- **`/tmp`**: create it in the build stage and copy it, or mount a `tmpfs` at runtime.
- **DNS configuration**: Docker injects `/etc/resolv.conf` and `/etc/hosts` at runtime, so lookups work;
  `/etc/nsswitch.conf` is missing, which only matters for cgo-based resolution.
- **Debugging tools**: use `docker debug`, or a debug sidecar sharing the namespaces, such as
  `docker run --rm -it --pid container:NAME --network container:NAME nicolaka/netshoot:v0.14` (Week 04).

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| cgo left on | `exec ...: no such file or directory` | `CGO_ENABLED=0` |
| No CA bundle | `x509: certificate signed by unknown authority` | Copy `ca-certificates.crt` |
| No zoneinfo | `unknown time zone` (only for non-UTC zones) | `-tags timetzdata` or copy zoneinfo |
| `USER nonroot` on scratch | `unable to find user nonroot` | Numeric `USER 65532:65532` |
| Shell-form `HEALTHCHECK` | `exec: "/bin/sh": not found`, always unhealthy | Exec form, binary checks itself |
| `InsecureSkipVerify: true` to "fix" TLS | Silent man-in-the-middle exposure | Ship the CA bundle |
