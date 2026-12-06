# Week 01 Exercises

Five exercises, in order of difficulty. Do them in order; later ones assume earlier ones.

**Rules of engagement**: try each exercise before opening `../solutions/`. Getting stuck for ten
minutes and then reading the solution teaches you far more than reading it first. When you do read a
solution, read the `explanation.md` as well, not just the commands.

Each exercise states explicit **acceptance criteria** and a **self-check** command whose output you can
compare against the expected result.

---

## Exercise 1 - Run your first containers

**Goal**: Get comfortable with `docker run` and its most important flags.

**Tasks**

1. Run the `hello-world` image and read its output fully. It explains what just happened.
2. Run an Nginx container in the background, named `web`, publishing it on host port 8080, using the
   image `nginx:1.27-alpine`. Confirm you can load http://localhost:8080 in a browser.
3. Run an Alpine container interactively and get a shell inside it. From that shell, run `ls /`,
   `ps aux`, and `hostname`. Exit the shell and observe what happens to the container.
4. Run a container that prints the current date and removes itself immediately afterwards.
5. Run Nginx a second time, named `web2`, also on host port 8080. Observe and read the error.

**Acceptance criteria**

- `docker ps` shows `web` with status `Up` and ports `0.0.0.0:8080->80/tcp`.
- The browser (or `curl http://localhost:8080`) returns the Nginx welcome page.
- You can explain, in one sentence, why the Alpine container stopped when you typed `exit`.
- You can explain why `web2` failed.

**Self-check**

```bash
docker ps --format '{{.Names}}\t{{.Image}}\t{{.Ports}}'
curl -s -o /dev/null -w "%{http_code}\n" http://localhost:8080   # expect 200
```

**Stretch**: publish Nginx on `127.0.0.1:8081:80` instead and explain the difference from `8081:80`.

---

## Exercise 2 - Inspect and debug a running container

**Goal**: Build the observation habits that make everything later possible.

**Tasks**

Using the `web` container from exercise 1:

1. Read its logs. Then generate a few requests (reload the page) and follow the logs live.
2. Get an interactive shell inside the container. Find the Nginx config file and the HTML document
   root. Replace the contents of `index.html` with your own text and reload the page in the browser.
3. Find the container's internal IP address using `docker inspect` with a Go template (not by reading
   the whole JSON blob).
4. Find out which processes are running inside the container.
5. Check the container's live CPU and memory usage.
6. Use `docker diff` to list what you changed in the writable layer. Explain what `C`, `A` and `D` mean.
7. Now `docker rm -f web` and run the same Nginx container again. Is your custom `index.html` still
   there? Explain why.

**Acceptance criteria**

- You retrieved the IP with a single `docker inspect -f ...` command.
- Your edited page rendered in the browser.
- `docker diff` showed your modified file.
- After recreating the container, the custom page is gone, and you can explain that this is the
  container's writable layer being discarded.

**Self-check**

```bash
docker inspect -f '{{.NetworkSettings.IPAddress}}' web
docker diff web
```

---

## Exercise 3 - Containerize the starter application

**Goal**: Write your first `Dockerfile` from scratch.

The folder [app/](app/) contains a tiny Node.js HTTP service. It has **no `Dockerfile`**. That is your
job. Read [app/README.md](app/README.md) first.

**Tasks**

1. Write a `Dockerfile` in `app/` that:
   - starts from `node:20-alpine`
   - sets `/app` as the working directory
   - copies the application files in
   - documents that the service listens on port 3000
   - starts the service
2. Build it with the tag `week01-app:1.0`.
3. Run it in the background, named `app1`, published on host port 3000.
4. Verify the endpoints: `/` returns a greeting, `/health` returns `{"status":"ok"}`, and `/info`
   returns the hostname and environment.
5. Run a **second** container from the same image, named `app2`, on host port 3001. Compare the
   `hostname` field in `/info` between the two. Explain what that proves about images and containers.
6. Run a third container with the environment variable `APP_GREETING` set to something custom and
   confirm the greeting changes.

**Acceptance criteria**

- `docker images` lists `week01-app:1.0`.
- `curl http://localhost:3000/health` returns `{"status":"ok"}`.
- `curl http://localhost:3001/info` returns a *different* hostname from port 3000.
- The third container's `/` response reflects your `APP_GREETING` value.

**Self-check**

```bash
curl -s http://localhost:3000/health
curl -s http://localhost:3000/info
curl -s http://localhost:3001/info
docker images week01-app
```

**Do not worry yet about**: layer ordering, `.dockerignore`, `npm ci`, non-root users, or image size.
Those are Weeks 02, 06 and 07. Right now the goal is a working image.

---

## Exercise 4 - Container lifecycle and signals

**Goal**: Understand states, exit codes and graceful shutdown.

**Tasks**

1. Create a container *without* starting it, then start it as a separate step. Confirm the state
   transition with `docker ps -a` after each step.
2. Run `docker run --name sleeper -d alpine sleep 300`. Stop it with `docker stop` and time how long
   the command takes. Then repeat with `docker kill`. Explain the difference in duration.
3. Run `docker run --name exiter alpine sh -c 'exit 42'`. Retrieve the exit code using
   `docker inspect` with a template.
4. Run a container that exceeds a memory limit and gets OOM-killed:
   `docker run --name hog -m 32m alpine sh -c 'dd if=/dev/zero of=/dev/null bs=1M count=1000'` may not
   trigger it, so instead allocate memory:
   `docker run --name hog -m 32m --name hog alpine sh -c 'tail /dev/zero'`.
   Check the exit code and the `OOMKilled` field.
5. Run the starter app from exercise 3 with `--restart unless-stopped`. Kill the container's main
   process from inside (`docker exec app1 kill 1`) and observe what Docker does.
6. List every stopped container, then remove all of them in a single command.

**Acceptance criteria**

- You can state the exit code of `exiter` (42) and how you obtained it.
- You can state the exit code of the OOM-killed container (137) and show `OOMKilled` is `true`.
- You observed the restart policy bringing the container back.
- `docker ps -a` is clean at the end.

**Self-check**

```bash
docker inspect -f '{{.State.ExitCode}} {{.State.OOMKilled}}' hog
docker ps -a --filter "status=exited" -q
```

---

## Exercise 5 - Debug three broken containers

**Goal**: Apply a diagnostic method, not guesswork. This is the exercise that most resembles real work.

For each scenario: reproduce it, diagnose it using only Docker commands, write down the root cause in
one sentence, then fix it.

**Scenario A - The container exits immediately**

```bash
docker run --name broken-a -d node:20-alpine
docker ps -a
```

Why did it exit? What would you change to make it stay running and actually serve something?

**Scenario B - The port is not reachable**

```bash
docker run --name broken-b -d -p 3002:3000 week01-app:1.0
```

Assume this starts fine but `curl http://localhost:3002` hangs or refuses. Work through the three
possible causes listed in `01-concepts.md` section 8 and determine which applies. Then deliberately
*create* the "app binds to 127.0.0.1" failure: run the image with `BIND_HOST=127.0.0.1` set, and
confirm that the published port stops working while the app is clearly running. Explain precisely why.

**Scenario C - "Command not found"**

```bash
docker run --name broken-c alpine bash
docker inspect -f '{{.State.ExitCode}}' broken-c
```

What is the exit code, what does it mean, and what is the actual root cause? Fix it two different ways.

**Acceptance criteria**

For each scenario you have written: the symptom, the command(s) that revealed the cause, the root cause
in one sentence, and the fix. Compare your write-up against
[../solutions/exercise-05/explanation.md](../solutions/exercise-05/explanation.md).

---

## Cleanup when you are finished

```bash
docker rm -f web web2 app1 app2 sleeper exiter hog broken-a broken-b broken-c 2>/dev/null
docker container prune -f
```

Leave `week01-app:1.0` in place. Week 02 improves it.
