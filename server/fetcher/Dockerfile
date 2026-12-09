# tradebook-fetcher. Build from server/: docker build -f fetcher/Dockerfile .
FROM node:22-alpine AS build
WORKDIR /app
COPY package.json package-lock.json tsconfig.base.json ./
COPY packages/shared/package.json packages/shared/
COPY fetcher/package.json fetcher/
COPY api/package.json api/
RUN npm ci
COPY packages/shared packages/shared
COPY fetcher fetcher
RUN npx tsc -b packages/shared fetcher

FROM node:22-alpine AS deps
WORKDIR /app
COPY package.json package-lock.json ./
COPY packages/shared/package.json packages/shared/
COPY fetcher/package.json fetcher/
COPY api/package.json api/
RUN npm ci --omit=dev -w @tradebook/fetcher

FROM node:22-alpine
# pg_dump for the nightly backup (same major version as the database), tini as PID 1.
RUN apk add --no-cache postgresql17-client tini \
    && mkdir -p /data/raw /backups && chown node:node /data/raw /backups
WORKDIR /app
ENV NODE_ENV=production
COPY --from=deps /app/node_modules node_modules
COPY --from=build /app/packages/shared/package.json packages/shared/
COPY --from=build /app/packages/shared/dist packages/shared/dist
COPY --from=build /app/fetcher/package.json fetcher/
COPY --from=build /app/fetcher/dist fetcher/dist
USER node
# Healthy while a round started within the last 30 minutes.
HEALTHCHECK --interval=60s --timeout=10s --start-period=120s \
    CMD node -e "process.exit(Date.now()-require('fs').statSync('/tmp/heartbeat').mtimeMs<1800000?0:1)"
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "fetcher/dist/main.js"]
