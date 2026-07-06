# github2synology - runs the backup script in a small, self-contained image
# so you don't depend on Synology's bundled git/curl/jq versions at all.
FROM alpine:3.20

LABEL org.opencontainers.image.title="github2synology" \
      org.opencontainers.image.description="Backs up all of a Github user's repositories (and wikis) to a local volume." \
      org.opencontainers.image.source="https://github.com/iamjairo/github2synology" \
      org.opencontainers.image.licenses="MIT"

RUN apk add --no-cache \
        bash \
        curl \
        jq \
        git \
        openssh-client \
        tzdata \
    && addgroup -g 1000 backup \
    && adduser -D -u 1000 -G backup -h /home/backup backup

WORKDIR /app
COPY github2synology.sh docker-entrypoint.sh /app/
RUN chmod +x /app/github2synology.sh /app/docker-entrypoint.sh

ENV BACKUP_PATH=/backup \
    CLONE_PROTOCOL=https \
    RUN_INTERVAL=86400 \
    RUN_ON_START=true \
    RUN_ONCE=false \
    HOME=/home/backup

VOLUME ["/backup"]

USER backup

HEALTHCHECK --interval=5m --timeout=10s --start-period=1m \
    CMD find "${BACKUP_PATH}/.last-success" -mmin -"$((RUN_INTERVAL / 60 + 30))" >/dev/null 2>&1 || exit 1

ENTRYPOINT ["/app/docker-entrypoint.sh"]
