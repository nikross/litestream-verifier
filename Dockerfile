# Litestream + sqlite3 + curl + supercronic (cron for containers)
FROM alpine:3.20

RUN apk add --no-cache ca-certificates sqlite tini bash curl yq

ARG LITESTREAM_VERSION=0.5.10
ARG SUPERCRONIC_VERSION=0.2.33
ARG TARGETARCH
RUN set -eux; \
    arch="${TARGETARCH:-}"; \
    if [ -z "$arch" ]; then \
      arch="$(uname -m)"; \
      case "$arch" in x86_64) arch=amd64 ;; aarch64) arch=arm64 ;; \
        *) echo "unsupported arch: $arch" >&2; exit 1 ;; \
      esac; \
    fi; \
    case "$arch" in \
      amd64) litestream_dl=linux-x86_64 ;; \
      arm64) litestream_dl=linux-arm64 ;; \
      *) echo "unsupported TARGETARCH: $arch" >&2; exit 1 ;; \
    esac; \
    curl -fsSL "https://github.com/benbjohnson/litestream/releases/download/v${LITESTREAM_VERSION}/litestream-${LITESTREAM_VERSION}-${litestream_dl}.tar.gz" \
      | tar -xz -C /usr/local/bin litestream; \
    chmod +x /usr/local/bin/litestream; \
    curl -fsSL -o /usr/local/bin/supercronic \
      "https://github.com/aptible/supercronic/releases/download/v${SUPERCRONIC_VERSION}/supercronic-linux-${arch}"; \
    chmod +x /usr/local/bin/supercronic

COPY --chmod=755 verify.sh generate-litestream-config.sh entrypoint.sh /usr/local/bin/
RUN mkdir -p /config

ENV LITESTREAM_CONFIG=/config/litestream.yml

ENTRYPOINT ["/sbin/tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["/usr/local/bin/supercronic", "/etc/crontab"]
