# syntax=docker/dockerfile:1
# Exercise 2 solution: a static Go binary on scratch that actually works.
# Build from week-06-advanced-builds/exercises:
#   docker build -t week06-hello:scratch -f ../solutions/exercise-02/Dockerfile go-app
FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod ./
COPY *.go ./
# CGO_ENABLED=0: a fully static binary; scratch has no libc to link against.
# -tags timetzdata: embed the time zone database (about 450 KB) so time.LoadLocation works.
# -trimpath -ldflags "-s -w": no build paths, no symbol table or DWARF debug info.
ARG VERSION=dev
RUN CGO_ENABLED=0 go build -trimpath -tags timetzdata \
      -ldflags "-s -w -X main.version=${VERSION}" -o /out/hello .

FROM scratch
# TLS needs a CA bundle to verify server certificates; scratch has none.
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /out/hello /hello
# A numeric UID: scratch has no /etc/passwd, so a user name cannot be resolved.
USER 65532:65532
EXPOSE 8080
# No shell or wget in scratch: the binary checks itself.
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 CMD ["/hello", "healthcheck"]
ENTRYPOINT ["/hello"]
