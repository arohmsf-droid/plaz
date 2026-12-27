FROM node:22-alpine

RUN apk add --no-cache clamav clamav-daemon clamav-libunrar curl \
    && mkdir -p /run/clamav /var/lib/clamav \
    && chown -R clamav:clamav /run/clamav /var/lib/clamav \
    && printf "LocalSocket /run/clamav/clamd.sock\nFixStaleSocket yes\nTCPSocket 3310\nTCPAddr 127.0.0.1\nUser clamav\nDatabaseDirectory /var/lib/clamav\nStreamMaxLength 25M\nMaxFileSize 25M\nMaxScanSize 100M\n" > /etc/clamav/clamd.conf

COPY server.mjs /app/server.mjs
COPY start.sh /app/start.sh
RUN chmod +x /app/start.sh
WORKDIR /app

ENV PORT=8080
ENV HOST=0.0.0.0
ENV CLAMD_HOST=127.0.0.1
ENV CLAMD_PORT=3310
ENV CLAMD_WAIT_SECONDS=60
ENV FRESHCLAM_INTERVAL_SECONDS=21600

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 CMD curl -fsS http://localhost:8080/health || exit 1

CMD ["/app/start.sh"]
