# Starter CLI - Week 02 (exercise 3, part C)

A small Python CLI. **You write the Dockerfile.** The goal is a container that behaves like the native
tool.

## Target behaviour

```bash
docker build -t week02-report:1.0 .

docker run --rm week02-report:1.0                     # default report, text format
docker run --rm week02-report:1.0 --help              # argparse usage text
docker run --rm week02-report:1.0 --version           # report-tool 1.0.0
docker run --rm week02-report:1.0 --format json       # JSON output
docker run --rm week02-report:1.0 --fail; echo $?     # exit code 3
```

Note what must be true for this to work: `--help` has to reach the Python program, not Docker. If you
only set `CMD`, then `docker run img --help` *replaces* the command with `--help`, and Docker tries to
execute a binary called `--help`. That is the lesson.

## Hints

- Base image: `python:3.12-alpine` (this script has no dependencies, so Alpine is safe here).
- `ENTRYPOINT` should be the thing that always runs. `CMD` should be the default argument.
- A good default `CMD` for a CLI is `["--help"]`, so that running the image with no arguments teaches
  the user how to use it. For this tool, running with no arguments producing a report is also a
  reasonable design; decide which you want and be able to justify it.
- Confirm your result with:
  ```bash
  docker inspect -f 'entrypoint={{.Config.Entrypoint}} cmd={{.Config.Cmd}}' week02-report:1.0
  ```

## Why a Python tool in a Docker week

To prove that none of this is Node-specific. The same layering, caching and `ENTRYPOINT` rules apply to
every language. Only the dependency-manifest filenames change, which is the table in section 5 of
[../../01-concepts.md](../../01-concepts.md).
