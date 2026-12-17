# Exercise 3 - Explanation

## The full run

```
== A. attestations ==
  127.0.0.1:5000/jobs:plain
    mediaType: application/vnd.oci.image.manifest.v1+json
    a single image manifest - there is no index, so nothing can ride along
  127.0.0.1:5000/jobs:1.0.0
    mediaType: application/vnd.oci.image.index.v1+json
    linux/amd64        the image itself
    unknown/unknown    attestation-manifest
  the base image, read out of the provenance:
    pkg:docker/node@24-alpine deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f

== B. signing ==
  tag 1.0.0 resolves to sha256:8e7247ff9d2f76fba2098a91a552e266590f1166d4b2b0279b701cabcbe8be30
  tags before signing:
      1.0.0
  key pair: 2 files (cosign.key cosign.pub )
  sign by digest: exit 0
  tags after signing:
      1.0.0
      sha256-8e7247ff9d2f76fba2098a91a552e266590f1166d4b2b0279b701cabcbe8be30.sig
  verification:
    127.0.0.1:5000/jobs@sha256:8e7247ff9d2f76fba…  exit 0   signature valid
    127.0.0.1:5000/jobs:1.0.0                      exit 0   signature valid
    127.0.0.1:5000/jobs:plain                      exit 10  no signatures found

== C. tampering ==
  the attacker pushed a different image to the same tag
    tag 1.0.0 now resolves to sha256:688ff47ace9712c94184dd8f7887244e3e3821256ea2a83b3863f39079de8aa3
    the signed digest was      sha256:8e7247ff9d2f76fba2098a91a552e266590f1166d4b2b0279b701cabcbe8be30
  verification after the swap:
    127.0.0.1:5000/jobs:1.0.0                      exit 10  no signatures found
    127.0.0.1:5000/jobs@sha256:8e7247ff9d2f76fba…  exit 0   signature valid
  and the old digest still serves the original image:
    original: ls: /usr/local/bin/helper: No such file or directory
    tampered: -rwsr-xr-x    1 root     root            28 Dec 17 07:46 /usr/local/bin/helper
```

cosign v2.6.1, buildx v0.30.1 with a `docker-container` driver, local `registry:3` over plain HTTP.
`--tlog-upload=false` on signing and `--insecure-ignore-tlog=true` on verification, so nothing in
this exercise is written to the public Rekor log. Run on 2026-12-17.

## Part A - where an attestation lives

Two builds of the same context, with and without `--sbom=true --provenance=mode=max`:

```
:plain   application/vnd.oci.image.manifest.v1+json   one manifest
:1.0.0   application/vnd.oci.image.index.v1+json      linux/amd64 + unknown/unknown
```

`:plain` is a bare image manifest. There is no index above it, so **there is nowhere for an
attestation to be attached** - the structure has no slot for one. Asking for attestations changes
the shape of what gets pushed, not just its contents: BuildKit wraps the image in an OCI image
index and adds a second manifest beside it.

That second manifest declares platform `unknown/unknown` and carries the annotation
`vnd.docker.reference.type: attestation-manifest` with a `vnd.docker.reference.digest` pointing at
the image it describes. The odd platform is the compatibility trick: a client walking the index for
a platform match skips it, so attestations ship through registries, mirrors and older tooling
without breaking anything. It is also why `docker pull` gives no hint they exist.

Note the knock-on from exercise 1: because the index now contains provenance, and provenance
records build time and builder identity, **the index digest changes on every build even when the
image manifest digest does not.** That is the same result from the other direction.

### The base image digest, and why it beats the SBOM

```
pkg:docker/node@24-alpine  deb5d6677935319519001805859a80efb24b45a7e9e291f574809f3b938eba6f
```

`--provenance=mode=max` records every resolved input under `buildDefinition.resolvedDependencies`,
pinned by digest. For "is this image affected by the new Node CVE?" that single line beats the
entire SBOM, for the reason Week 07 exercise 5 measured: **the SBOM does not contain Node.js.**
Official `node` images unpack a release tarball into `/usr/local` instead of installing through
`apk`, so no package database knows the runtime is there and no analyser lists it. The component
with the longest CVE history in the image is the one the inventory omits.

Provenance fills that hole from a different direction. It does not say "Node 24.9.0 is installed";
it says "this image was built from `node:24-alpine` at digest `deb5d667…`", which resolves to the
same answer and is recorded by the builder rather than inferred afterwards. Matching an advisory
against a base image digest is a lookup; inferring it from a package list that omits the package is
impossible.

The other half of its value is what it proves about the build. Months later, "was this built from
the base we think it was?" cannot be answered from the Dockerfile in git - that file may have been
edited since - nor from the tag, which may have been re-pointed. The provenance travels with the
image.

## Part B - signing, and the thing it adds to the registry

```
tags before:  1.0.0
tags after:   1.0.0
              sha256-8e7247ff9d2f76fba2098a91a552e266590f1166d4b2b0279b701cabcbe8be30.sig
```

The signature is **not** inside the image, and the image was not modified - its digest is unchanged,
which it has to be, or signing would invalidate itself. cosign pushes a separate small artifact and
names it by convention: take the digest of the thing being signed, replace the `:` with a `-`,
append `.sig`. That string is the address where a verifier will look.

This convention is the whole mechanism, and it explains every result in part C.

```
by digest   exit 0   signature valid
by tag      exit 0   signature valid
:plain      exit 10  no signatures found
```

**Verifying by tag worked.** `cosign verify 127.0.0.1:5000/jobs:1.0.0` exits 0, because cosign
resolves the tag to a digest first, and at that moment the tag pointed at the signed digest. Should
it work? It is doing the right thing for the question it was asked - but the question is weaker than
it looks, and part C is what that weakness costs.

`:plain` exits **10** rather than 1. A distinct exit code for "no signature found" is deliberate and
worth using in a gate: it separates "this artifact is unsigned" from "cosign could not reach the
registry", and treating those the same is how a verification step ends up passing during an outage.

## Part C - the tamper, and the error message that matters

The attacker rebuilt the image with one addition and pushed it to the same tag:

```dockerfile
FROM week08-jobs:ci
USER root
RUN printf '#!/bin/sh\nexec /bin/sh "$@"\n' > /usr/local/bin/helper && chmod 4755 /usr/local/bin/helper
USER node
```

A setuid-root shell. The container still runs as `node`, the application still works, and every
functional test still passes:

```
original: ls: /usr/local/bin/helper: No such file or directory
tampered: -rwsr-xr-x    1 root     root            28 Dec 17 07:46 /usr/local/bin/helper
```

(It is worth noting that Week 07's `no-new-privileges` and dropped capabilities would stop that
setuid bit from being useful at runtime. The supply chain is a second layer, not the only one - but
the image should never have arrived.)

Verification after the swap:

```
by tag                 exit 10  no signatures found
by original digest     exit 0   signature valid
```

**Read the failure message carefully: "no signatures found", not "signature invalid".** Nobody
broke any cryptography. The tag now resolves to `sha256:688ff47a…`, so cosign looks for
`sha256-688ff47a….sig`, and nothing is there. The verification fails by *absence*.

That distinction is practical. A gate written as "cosign verify must not report an invalid
signature" would be looking for a message that never appears in a real attack. The only safe
formulation is: cosign must **exit 0**. Anything else - 10, 1, a timeout - is a failure.

The second line is the happy result. The original digest still verifies and still serves the
original image, because a digest is a content address: `sha256:8e7247ff…` names those exact bytes
and cannot be made to name anything else. Re-pointing the tag did not touch it.

### Signing a tag and signing a digest

cosign signs a digest. It only ever signs a digest - give it a tag and it resolves that tag first.
So "sign a tag" is not a thing that can happen; the choice is entirely on the **verification** side,
and the two are not equivalent.

Verification by tag asks: *does whatever this tag currently points at have a valid signature?* It
passed in part B and failed in part C, with no change to the signature, the key, or the original
image. It is a time-of-check question, and there is a gap between the check and the pull in which
the tag can move. A deployment that verifies `app:1.0.0` and then pulls `app:1.0.0` has made two
independent lookups of a mutable pointer.

Verification by digest asks: *do these exact bytes have a valid signature?* There is no window,
because the reference cannot be re-pointed.

Hence the rule: **resolve the tag to a digest once, verify that digest, and deploy that digest.**
Exercise 4 measures what happens when a deployment references a tag instead, and the answer is that
a `docker compose up -d` which changed nothing in your files silently runs someone else's image.

## Part D - keyless signing (written)

Not runnable here: keyless signing needs an OIDC token that only a real CI provider can issue.

**1. What `cosign sign --yes` does differently in GitHub Actions.** With a key pair, cosign signs
with a private key you generated and stored. Keyless, it generates an ephemeral key pair in memory,
requests an OIDC identity token from the Actions runtime (which is what `id-token: write` permits),
and sends the token plus the public key to Fulcio, a certificate authority. Fulcio returns a
short-lived X.509 certificate - about ten minutes - binding that public key to the workflow identity
in the token. cosign signs, uploads the signature and certificate, and the private key is discarded.
`--yes` suppresses the confirmation prompt for the transparency log upload, which is non-interactive
in CI. The point is that there is **no long-lived signing key to store, rotate, or leak** - which is
the single most common way signing programmes fail.

**2. What Rekor records, and what it does not.** Rekor is a public, append-only transparency log.
Each entry holds the signature, the public key or certificate, the signed artifact's digest, and a
timestamp, countersigned by the log. Because the certificate expired minutes after it was issued,
the log entry is what proves the signature was made while the certificate was valid - without it,
verification would fail the moment the certificate expired.

What it does **not** record: the image contents. Only the digest goes in. But a digest plus the
certificate identity is not nothing - the entry publishes that
`repo:myorg/myrepo:ref:refs/heads/main` signed an artifact at a particular time, so the existence
of a private repository, its workflow paths and its release cadence become public. That is the
tradeoff behind `--tlog-upload=false`, which this exercise uses because nothing here belongs in a
public log, and which you should not use in production without replacing it with a private Rekor.

**3. What `cosign verify --certificate-identity-regexp … --certificate-oidc-issuer …` asserts.**
That the signature is valid for the image digest; that the signing certificate chains to Fulcio;
that the certificate's SAN matches the identity pattern; that it was issued by the named OIDC
issuer; and that a Rekor entry places the signature inside the certificate's validity window.
Together: *this digest was signed by that workflow, in that repository, at that time.*

What it does **not** assert - and this is the part that gets skipped:

- **That the image is good.** Signing is an attestation of origin, not of quality. A workflow that
  builds a vulnerable image signs it just as happily.
- **That the source commit was reviewed.** Branch protection is a separate control. Without it, a
  workflow triggerable from a fork or a direct push produces perfectly valid signatures.
- **That the workflow itself was not tampered with.** If an attacker can modify the workflow file on
  `main`, they can make it sign anything, under the correct identity.
- **Anything at all, if the regexp is loose.** `--certificate-identity-regexp '.*'` accepts a
  signature from any GitHub workflow on earth, including one in the attacker's own repository. Both
  flags must be set and tight; the issuer alone is close to meaningless.

## Running this locally

Two things cost time and are worth recording:

**cosign in a container runs as uid 65532.** `generate-key-pair` writes `cosign.key` to the working
directory and fails with `permission denied` unless the mounted directory is writable by that uid;
`chmod 777` on a throwaway directory is the quick answer.

**A plain-HTTP local registry needs three flags**: `--allow-insecure-registry` and
`--allow-http-registry` on every cosign call, plus `--network host` so the container can reach
`127.0.0.1:5000`. Omitting them produces TLS errors that look like registry problems.

## Common mistakes

| Mistake | Symptom | Fix |
| --- | --- | --- |
| Expecting attestations from the default builder | `--sbom=true` produces nothing, silently | `docker buildx create --driver docker-container` |
| Expecting an attestation on a plain manifest | `:plain` has one manifest and no index | Attestations require an OCI index; the flags change the push shape |
| Treating the `unknown/unknown` manifest as corruption | An unrecognised platform in the index | That is the attestation, deliberately invisible to platform matching |
| Relying on an SBOM for base image CVEs | Node.js is in no SBOM of a `node:` image | Read the base digest from `--provenance=mode=max` |
| Believing signing changes the image | Expecting a new digest after `cosign sign` | The signature is a separate `sha256-<digest>.sig` tag |
| Verifying by tag | Passes today, passes after the swap for the wrong reason, fails later | Resolve to a digest once, verify and deploy that digest |
| Gating on "signature invalid" | Real tampering reports `no signatures found` instead | Gate on `cosign verify` exiting 0, nothing else |
| Treating exit 10 and exit 1 alike | A registry outage reads as "unsigned", or vice versa | 10 is "no signature"; distinguish it from transport failure |
| `--certificate-identity-regexp '.*'` | Any workflow in the world verifies | Pin both the identity pattern and the OIDC issuer |
| Reading a valid signature as "this image is safe" | Signed, vulnerable images in production | Signing proves origin; the scan gate is a different question |
