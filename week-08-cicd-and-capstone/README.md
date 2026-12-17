# Week 08 - CI/CD and Capstone

> Everything from the previous seven weeks, automated, verified, shipped - and then rolled back.

Week 07 produced a stack you could defend. This week makes it reproducible: four gates that run on
every change, a measured answer to "is the cache worth it", a signature that fails on a tampered
tag, and a rollback that teaches you which half of a deployment Compose does not roll back.

The week ends with the capstone: the whole application taken through every week's standard at once,
checked by a script, with that script proved by breaking each row on purpose.

## Who this week is for

Anyone who has a stack they would be happy to run (Week 07) and now has to hand it to a pipeline,
a registry and a colleague at 3 a.m.

## Learning outcomes

By the end of this week you should be able to:

1. Build a pipeline as four independent gates - lint, test, scan, push - and say what class of
   problem each one catches that the others cannot.
2. Prove a gate works by making it fail, and explain why a gate that has never gone red is not a
   gate.
3. Measure what a build cache is worth on an empty runner, including the cost of writing it, and
   name a case where it is worth nothing.
4. Attach SBOM and provenance attestations, read the base image digest out of the provenance, and
   explain why that beats the SBOM for a base image CVE.
5. Sign an image with cosign, verify it, and explain exactly how verification fails against a
   re-pointed tag - and why the error is not the one you expect.
6. Deploy by digest, roll back under load with numbers rather than impressions, and state the rule
   that migrations must satisfy for a rollback to be real.
7. Write a GitHub Actions workflow whose `permissions:` block you can justify line by line.
8. Grade a stack against a rubric where every row is checkable by a command, and test the checker.

## Time budget

Roughly 10 to 12 hours.

- Reading `01-concepts.md`: 2.5 hours
- Videos from `02-resources.md`: 1 hour
- Exercises 1 to 4: 4 to 5 hours (exercise 2 is the longest: twenty-odd builds, most of them cold)
- Capstone: 2 to 3 hours
- Solutions and interview questions: 1.5 hours

## Prerequisites

- Weeks 01 to 07 completed. The application, the Dockerfile and the hardened stack all come
  directly from Week 07; nothing is copied.
- About 3 GB of free disk. Exercise 2 runs `docker buildx prune -af` several times, which **empties
  the build cache for everything else on your machine**.
- Internet access for base images and the hadolint, Trivy, cosign and registry images.
- A GitHub account is useful for reading the workflow in context, but nothing here requires one -
  every gate runs locally against `registry:3` on `127.0.0.1:5000`.
- **Windows users**: the scripts are bash. Run them from Git Bash or WSL.

## Files in this folder

| File | What it is for |
| --- | --- |
| [01-concepts.md](01-concepts.md) | Gates, caches, tags and digests, attestations, signing, release and rollback |
| [02-resources.md](02-resources.md) | Videos, the Actions and cosign documentation, and the specifications worth knowing |
| [03-cheatsheet.md](03-cheatsheet.md) | Every command, flag and workflow snippet used this week |
| [interview-questions.md](interview-questions.md) | Level 1, 2 and 3 questions on pipelines, supply chain and release |
| [exercises/](exercises/) | Starter material, four exercises and the capstone rubric |
| [solutions/](solutions/) | Worked solutions with real measured output |

## Suggested order

1. Read `01-concepts.md` sections 1 to 4 (what a pipeline is for, the four gates, failing a gate on
   purpose, CI runners), then do exercise 1.
2. Read sections 5 and 6 (the build cache on a cold runner, cache backends), then do exercise 2.
3. Read sections 7 to 10 (tags against digests, attestations, signing, verification), then do
   exercise 3.
4. Read sections 11 and 12 (release by digest, rollback and migrations), then do exercise 4.
5. Read sections 13 and 14 (writing a rubric you can run, what a checker cannot check), then do the
   capstone.
6. Work through the interview questions.

## Completion checklist

- [ ] I built four gates and made each one fail on purpose.
- [ ] I can name two serious problems in a Dockerfile that hadolint does not report, and say why.
- [ ] I know why a smoke test has to run against the built image, with an example that only it catches.
- [ ] I measured cold against warm build time, three runs each, with the cache pruned between them.
- [ ] I know what `--cache-to` costs a build that was happening anyway, as a number.
- [ ] I can explain why the index digest changes on an unchanged rebuild but the image manifest digest does not.
- [ ] I read a base image digest out of a provenance attestation.
- [ ] I watched `cosign verify` fail against a re-pointed tag, and I know why the error says "no signatures found".
- [ ] I can say in one sentence why a deployment must reference a digest.
- [ ] I measured a rollback: how long it took, and how many requests failed.
- [ ] I broke a rollback with a migration, and I can state the rule that would have prevented it.
- [ ] My `verify.sh` has gone red for every row, because I broke every row.
- [ ] I can name four things my checker does not check, and how I would catch them instead.

## Common traps this week

- Treating a Dockerfile linter as a security gate.
- A pipeline that has only ever been green, so nobody knows whether any gate works.
- Appending `|| true` to a gate instead of configuring its threshold.
- Testing the source tree and calling it testing the image.
- Pushing from pull request builds.
- Testing an image after pushing it rather than before.
- Measuring a "warm" build without pruning, and expecting CI to reproduce a laptop's 3 seconds.
- Re-exporting the cache after the change you are trying to measure.
- `mode=max` by default, without measuring whether it caches anything extra.
- Deploying a tag, and believing the version string on it.
- Verifying a signature by tag.
- Gating on the words in cosign's error rather than on its exit code.
- `--certificate-identity-regexp '.*'`, which verifies that somebody, somewhere, signed something.
- Reading a valid signature as evidence the image is safe.
- Assuming a rollback restores the database.
- Renaming a column in a migration.
- Trusting a green health check to mean a rollback worked.
- A `verify.sh` that prints `ok` for a row it does not test.

---

Previous: [Week 07 - Production Readiness and Security](../week-07-production-and-security/README.md) |
Course plan: [COURSE-PLAN.md](../COURSE-PLAN.md)
