FROM node:22-alpine

RUN apk add --no-cache clamav clamav-daemon clamav-libunrar curl \
    && mkdir -p /run/clamav /var/lib/clamav \
    && chown -R clamav:clamav /run/clamav /var/lib/clamav

COPY server.mjs /app/server.mjs
WORKDIR /app

ENV PORT=8080
ENV CLAMD_HOST=127.0.0.1
ENV CLAMD_PORT=3310

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --retries=3 CMD curl -fsS http://localhost:8080/health || exit 1

CMD ["sh", "-c", "freshclam || true; clamd & sleep 3; node /app/server.mjs"]
