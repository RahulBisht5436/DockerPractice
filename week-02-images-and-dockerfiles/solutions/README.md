# Week 02 Solutions

Each folder holds the reference answer plus an `explanation.md` covering the reasoning, the
alternatives, and the mistakes people usually make.

**Exercises 1, 2 and 5 contain real measured numbers**, taken on Docker Engine 29.1.3 against the
starter app in this repository. Your absolute values will differ; the ratios and the *reasons* are the
result. Compare your measurements against them, and if they differ wildly, work out why before moving
on, because that gap usually hides a misunderstanding.

## Contents

| Folder | Exercise | Reference files |
| --- | --- | --- |
| [exercise-01/](exercise-01/) | Build cache lab | `Dockerfile` (correct ordering) |
| [exercise-02/](exercise-02/) | `.dockerignore` | `.dockerignore` grouped by reason |
| [exercise-03/](exercise-03/) | `CMD` / `ENTRYPOINT` / signals | `Dockerfile.combinations`, `Dockerfile.report-tool` |
| [exercise-04/](exercise-04/) | `ARG`, `ENV`, labels, tags | `Dockerfile`, `commands.sh` |
| [exercise-05/](exercise-05/) | Fixing a bad Dockerfile | `Dockerfile.fixed` |

## Headline results, if you only read one thing

| Measurement | Before | After |
| --- | --- | --- |
| Build after a one-line source edit (ex. 1) | 8.4 s | 3.8 s |
| Cold build (ex. 1) | 19.0 s | 6.7 s |
| Build context transferred with `COPY . .` (ex. 2) | 12.01 MB | 130 B |
| Secret readable inside the image (ex. 2) | yes | no |
| Image size (ex. 5) | 2.06 GB | 198 MB |
| hadolint findings (ex. 5) | 11 | 0 |

## Applying the reference files

The solutions live here rather than in `exercises/` so the exercises stay unsolved. To use one:

```bash
cp solutions/exercise-01/Dockerfile exercises/app/Dockerfile
cp solutions/exercise-02/.dockerignore exercises/app/.dockerignore
cp solutions/exercise-03/Dockerfile.report-tool exercises/report-tool/Dockerfile
```

On PowerShell, use `Copy-Item` with the same arguments.

## A reviewing habit worth building

For exercise 5 in particular, write your problem list **before** building and **before** running
hadolint. Then compare three lists: yours, hadolint's, and the solution's. The interesting cells are:

- Things hadolint caught that you missed, which tells you which mechanical rules to internalise.
- Things you caught that hadolint cannot, which is the part of review that cannot be automated and is
  therefore the part you are actually paid for.
