# Exercise 4 - Explanation

## The full run

```
== A. the password as an environment variable: where it ends up ==
searching for the database password (24 characters):
  docker compose config                                FOUND
  docker inspect api (Config.Env)                      FOUND
  api: /proc/1/environ                                 FOUND
  api: env of a child process                          FOUND
  api: container logs                                  not found
  docker inspect worker (Config.Env)                   FOUND
  worker: /proc/1/environ                              FOUND
  worker: env of a child process                       FOUND
  docker inspect db (Config.Env)                       FOUND
  db: /proc/1/environ                                  not found
  db: env of a child process                           FOUND
  image history (week07-jobs:1.0)                      not found
  api: GET /info                                       not found

== B. the same password delivered as a file ==
  PGPASSWORD left in the merged configuration: 1 (the x-app-env extension block, not a service)
searching for the database password (24 characters):
  docker compose config                                not found
  docker inspect api (Config.Env)                      not found
  api: /proc/1/environ                                 not found
  api: env of a child process                          not found
  docker inspect worker (Config.Env)                   not found
  worker: /proc/1/environ                              not found
  worker: env of a child process                       not found
  docker inspect db (Config.Env)                       not found
  db: /proc/1/environ                                  not found
  db: env of a child process                           not found
  image history (week07-jobs:1.0)                      not found
  api: GET /info                                       not found

== C. what the container actually has ==
  /run/secrets:
    -rwxrwxrwx    1 1000     1000            25 Dec 17 05:02 db_password
  mount: bind, writable=false
  readable by the app user (uid 1000): yes
  bytes in the file: 25 for a 24-character password
  print-config.js: {... "pgPasswordSet":true,"pgPasswordSource":"file", "uid":1000,"gid":1000 ...}
  a job still round-trips: {"id":"1","status":"queued","created_at":"2026...

  the same check with the file on a Linux filesystem, owner 1000, mode 600:
    container uid 1000  -rw------- 1000:1000 -> readable
    container uid 1001  -rw------- 1000:1000 -> EACCES

== D. exercise 1's probe 5, revisited on the hardened stack ==
  1. modify the application code (/app/src/api.js)           blocked
  2. plant a file in the home directory                      blocked
  3. write a payload to /tmp and execute it                  blocked
  4. reach the internet (download or exfiltrate)             blocked
  5. read the database password from the environment         blocked
  6. (root) add a user to /etc/passwd                        blocked
  7. (root) plant a binary in /usr/local/bin                 blocked
  8. (root) take ownership of a file (CAP_CHOWN)             blocked
  9. (root) read another user's 0600 file (CAP_DAC_OVERRIDE) blocked
  10. (root) create a device node (CAP_MKNOD)                blocked
  11. (root) open a raw packet socket (CAP_NET_RAW)          blocked

== E. rotating the password on an existing volume ==
api: created (exit 0)
migrate: exited (exit 1)
  migrate said: "code":"28P01","err":"password authentication failed for user \"
  GET /ready through the proxy: 502 (nginx has no API to forward to)
  rotating it in the database as well:
    ALTER ROLE
  GET /ready after ALTER USER: {"ready":true,"checks":{"postgres":"ok","redis":"ok"}}

== F. where the password still is ==
  on the host, in the project directory:
    mode -rwxrwxrwx, owner rahul, 23 bytes
  named in docker inspect, as a bind mount:
    bind .../exercises/stack/secrets/db_password.txt
  inside the container, for anyone who can run docker exec:
    23 bytes at /run/secrets/db_password
  and in Postgres, as a SCRAM verifier:
    SCRAM-SHA-256$40...
```

## Part A - where an environment variable goes

Eight places, from one line of YAML. The pattern is worth stating precisely, because people usually
think of environment variables as living "in the process":

- **`docker compose config`** - the rendered configuration, which is exactly what people paste into
  chat messages, CI logs and bug reports when asking for help.
- **`docker inspect` (`Config.Env`)** - stored in the container's configuration on disk, readable by
  anyone with access to the daemon, and preserved for stopped containers until they are removed.
- **`/proc/1/environ`** - readable by the process itself, which is what makes it exercise 1's
  probe 5: any code execution in the container reads it, and no filesystem or capability control
  applies, because nothing is being violated.
- **The environment of every child process**, including anything the application shells out to, and
  anything an attacker starts.

And two places it was **not** found, which are worth as much:

- **The logs**, because this application never logs its configuration values - `describeConfig()`
  reports `pgPasswordSet: true` and `pgPasswordSource`, never the value. That is a deliberate design
  choice in `config.js`, not a property of environment variables.
- **`docker history`**, because the password was never baked into the image. Week 02 covered the
  version of this mistake where it is.

**The most interesting line in part A is `db: /proc/1/environ   not found`.** The official Postgres
entrypoint unsets `POSTGRES_PASSWORD` from its own environment after using it, so by the time the
server is running, PID 1's environment is clean. And it barely helps: the same password was still
found in `docker inspect db` and in `docker exec db env`, because both come from the container's
stored configuration rather than from PID 1's memory. An image author doing their best cannot fix a
delivery mechanism that is wrong.

## Part B - the fix, and the two traps in it

After the change, every probe reports `not found`. Two things had to be right for that.

**Trap 1: `!reset` does not survive a YAML merge key.** The first version of
`compose.secrets.yaml` shared the override through an anchor:

```yaml
x-pg-secret: &pg-secret
  environment:
    PGPASSWORD: !reset null        # looks right, does nothing
services:
  api:
    <<: *pg-secret
```

`docker compose config` still showed `PGPASSWORD: <the password>` on `api`, `worker` and `migrate` -
while `db`, whose `!reset` was written directly in the service, was clean. Compose's `!reset` tag is
not carried through `<<`. The solution writes the three lines out per service, and the lesson
generalises: **after any change that is supposed to remove a secret, grep the rendered configuration
rather than reading the source.**

```bash
docker compose -f compose.yaml -f compose.secrets.yaml config | grep PGPASSWORD
```

**Trap 2: the variable still has to exist.** The base file contains
`PGPASSWORD: ${PGPASSWORD:?PGPASSWORD is not set}`, and interpolation happens while that file is
read - before any override is merged. `!reset` can delete the resulting value from the service, but
it cannot make the base file stop requiring the variable. So `.env` keeps a **placeholder**, and the
real password exists only in `secrets/db_password.txt`.

That is also why one `PGPASSWORD:` remains in `docker compose config`: the `x-app-env` extension
block, which Compose echoes verbatim because `x-` fields are passed through untouched. **If you had
left the real password in `.env`, resetting it on every service would still leak it there.** The
clean end state is to remove the variable from the base file entirely, which is what the Week 08
capstone stack does.

## Part C - what a Compose file secret actually is

It is **a read-only bind mount of a host file at `/run/secrets/<name>`**. Nothing more. Knowing that
answers most of the questions people have about it.

**The newline.** `echo pass > file` writes 25 bytes for a 24-character password. Both sides strip it:
the Postgres entrypoint removes one trailing newline from every `*_FILE` value, and `config.js` does
the same with `content.replace(/\r?\n$/, '')`. A client that read the file verbatim would send
`"w7-correct-horse-battery\n"` and get `28P01 password authentication failed` - with a password that
looks completely correct in every log and every editor. This is the single most common bug when
moving to file-based secrets, and it is worth testing for deliberately. (`printf` instead of `echo`
avoids creating it, but you cannot rely on every tool and every colleague doing that.)

**Permissions are yours to get right.** Compose's `uid`, `gid` and `mode` attributes for secrets only
apply under Swarm; for a plain Compose file they are ignored, and the container sees the host file's
ownership and mode. The run proves it on a Linux filesystem with a `0600` file owned by UID 1000:

```
container uid 1000  -rw------- 1000:1000 -> readable
container uid 1001  -rw------- 1000:1000 -> EACCES
```

So the file must be readable by the UID the container runs as, and `0600` plus matching ownership is
the right target. **On a Windows drive every file reports `0777`**, which is why part C shows
`-rwxrwxrwx`: the mode there is fiction, and a setup that "works on my machine" can fail with
`EACCES` the first time it runs on a Linux host. Check it on the platform you deploy to.

## Part D - probe 5 is finally closed

Exercise 1 ended with ten of eleven attacks blocked and one left over: reading the password out of
`/proc/1/environ`. With the hardening and the secrets override stacked, **all eleven are blocked**.

That is the whole argument for file-based secrets in one line. The hardening could not fix probe 5
with any combination of capabilities, read-only mounts or user IDs, because the process was reading
its own legitimate configuration. The only fix was to stop putting the password there.

What file delivery buys, specifically:

- It is not in `docker inspect`, so it does not leak to everyone with daemon access or into a
  support bundle.
- It is not inherited by child processes, so a shell-out does not carry it.
- It can have file permissions, which an environment variable cannot.
- It can be rotated by writing the file, without recreating the container's configuration - though
  see part E for what "rotated" really requires.

## Part E - rotating a password is not editing a file

Writing a new password into the file and recreating the containers produced this:

```
migrate: exited (exit 1)   "code":"28P01","err":"password authentication failed for user \"jobs\""
api:     created           -- never started
GET /ready through the proxy: 502
```

**`POSTGRES_PASSWORD_FILE` is only read by `initdb`, and `initdb` only runs once**, on an empty data
directory. On every later start the Postgres image sees an initialised volume and skips
initialisation entirely, so the variable is still set and completely inert. The database kept the
old password; only the clients changed. Rotation needs a statement, not a file edit:

```sql
ALTER USER jobs PASSWORD 'the new password';
```

After that, `/ready` returned `{"ready":true,...}` on the same volume.

Two details worth noticing in the failure. First, the API never even started: it is
`created`, not `exited`, because `depends_on: migrate: condition: service_completed_successfully`
was never satisfied. **The first service to fail was the migration job, and the error surfaced two
services away as a 502 from nginx** - so read the dependency chain, not just the front door.
Second, exit 1 with a clear `28P01` in the log is what a well-behaved client looks like; the Week 05
retry loop made it try fifteen times first, which is why there is a twenty-second gap between cause
and symptom.

For a real rotation with no downtime you cannot do either step "first", because there is a window
where one side has the new value and the other does not. The usual answers are to allow two valid
credentials at once (a second database role, or `scram` plus a grace period), or to accept a short
maintenance window and do it in one ordered operation. Either way it is a procedure, not a file edit,
and this exercise exists so that nobody discovers that at 2 a.m.

## Part F - an honest list of what this does *not* protect against

File-based Compose secrets fix delivery. They are not a secret manager.

| Still exposed | To whom |
| --- | --- |
| `secrets/db_password.txt` on the host, in plaintext | Anyone who can read the project directory, any host backup, any filesystem snapshot, and anyone who recovers the disk |
| The bind mount's source path in `docker inspect` | Anyone with daemon access - it tells them exactly where to look |
| `/run/secrets/db_password` inside the container | Anyone who can `docker exec`, which exercise 1 showed is root on the host |
| The password in the application's own memory | A core dump, a heap snapshot, a debugger, an `/info` endpoint someone adds later |
| The SCRAM verifier in `pg_authid` | A database superuser or anyone with the data directory. Not plaintext, but offline-crackable |

And the things it does not provide at all: **no encryption at rest, no access audit, no expiry, no
rotation, no revocation, and no way to tell whether a secret has leaked.** Those come from a secret
manager - HashiCorp Vault, AWS Secrets Manager, SOPS with age for files kept in git - and the
container-side mechanism stays the same: the manager writes a file, the application reads it. Moving
from `environment:` to `secrets:` is the step that makes adopting one of those easy later, which is
most of its value.

A note on the other orchestrators, since the same word means different things: **Swarm** secrets are
stored encrypted in the Raft log and mounted as a `tmpfs`, which is genuinely better than a bind
mount. **Kubernetes** Secrets are base64-encoded, *not* encrypted, unless encryption at rest is
explicitly enabled on etcd - a detail that surprises people who assume the name implies the
property.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| `!reset` shared through a YAML anchor | The variable is still in the container; the file looks right | Write it per service, and grep `docker compose config` |
| Adding `*_FILE` without removing the plain variable | Both are set; the app may pick either, or error | `config.js` refuses when both are set; `!reset` the old one |
| Leaving the real password in `.env` | `docker compose config` still prints it from the `x-` block | Placeholder in `.env`; the real value only in the secret file |
| `echo` into the secret file, and a client that does not strip | `28P01` with a password that looks correct everywhere | Strip one trailing newline, as the Postgres image does |
| Assuming `uid`/`gid`/`mode` work in Compose | `EACCES` on a Linux host; fine on Windows | They are Swarm-only; set the host file's owner and mode yourself |
| Rotating by editing the file | `28P01`, and a 502 two services away | `ALTER USER` as well; the file is only read by `initdb` |
| Committing `secrets/` | The password is in git history forever | `.gitignore` excludes it; verify with `git check-ignore -v` |
| Treating file secrets as "secrets solved" | A plaintext file on the host, with no audit or rotation | It is a delivery mechanism; add a manager when the threat model needs one |
