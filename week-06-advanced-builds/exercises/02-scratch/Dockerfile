# Exercise 2 starter: a Go binary in a scratch image. It builds. It does not work.
# Build from the exercises folder:
#   docker build -t week06-hello:broken -f 02-scratch/Dockerfile go-app
FROM golang:1.27 AS build
WORKDIR /src
COPY go.mod ./
COPY *.go ./
RUN go build -o /out/hello .

FROM scratch
COPY --from=build /out/hello /hello
EXPOSE 8080
ENTRYPOINT ["/hello"]
