FROM alpine:3.22

RUN apk add --no-cache \
    bash \
    ca-certificates \
    coreutils \
    curl \
    inotify-tools \
    jq \
    openssl

COPY rootfs/run.sh /run.sh
RUN chmod 755 /run.sh

CMD ["/run.sh"]
