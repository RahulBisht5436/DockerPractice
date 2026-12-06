# Week 01 Solutions

## How to use this folder

Each `exercise-0N/` folder contains:

- `commands.sh` or the actual solution files (`Dockerfile`, etc.)
- `explanation.md` - why this solution, what the alternatives are, and the mistakes people usually make

**Use them to check your answer, not to produce it.** The acceptance criteria in
[../exercises/README.md](../exercises/README.md) are deliberately objective so that you can verify your
own work first. If your approach differs from the solution but satisfies the acceptance criteria, that
is usually fine; read the explanation to see whether the difference matters.

A useful discipline: before reading `explanation.md`, write down *your* reasoning in one or two
sentences. Then compare. The gaps between your reasoning and the explanation are the actual learning.

## Contents

| Folder | Exercise |
| --- | --- |
| [exercise-01/](exercise-01/) | Run your first containers |
| [exercise-02/](exercise-02/) | Inspect and debug a running container |
| [exercise-03/](exercise-03/) | Containerize the starter application |
| [exercise-04/](exercise-04/) | Container lifecycle and signals |
| [exercise-05/](exercise-05/) | Debug three broken containers |

## A note on shell differences

Command files use bash syntax. On Windows PowerShell:

- Replace line-continuation `\` with a backtick `` ` `` or just put the command on one line.
- `$(pwd)` becomes `${PWD}`.
- `2>/dev/null` becomes `2>$null`.
- `/dev/null` as a curl output target becomes `NUL`.

Everything else is identical, because the `docker` CLI itself is the same on every platform.
