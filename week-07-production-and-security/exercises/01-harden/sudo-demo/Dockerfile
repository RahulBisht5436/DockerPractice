# An image with a classic mistake: it "runs as non-root", and also ships passwordless sudo for
# convenience during development. Exercise 1 part B uses it to show what no-new-privileges prevents.
#   docker build -t week07-sudo-demo sudo-demo
FROM alpine:3.22
RUN apk add --no-cache sudo \
 && adduser -D -u 1000 app \
 && echo 'app ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/app \
 && chmod 0440 /etc/sudoers.d/app
USER app
CMD ["sh", "-c", "id && sudo id"]
