FROM node:24-alpine AS builder

WORKDIR /app

COPY package.json package-lock.json ./
RUN npm ci

COPY tsconfig.json ./
COPY src/ ./src/
RUN npm run build && npm prune --omit=dev

FROM node:24-alpine

ENV NODE_ENV=production
WORKDIR /app

COPY --from=builder /app/package.json ./
COPY --from=builder /app/node_modules ./node_modules
COPY --from=builder /app/dist ./dist

# APNs key: set APNS_KEY_CONTENT to the base64-encoded .p8 content, or mount the
# file, readable by uid 1000, and set APNS_KEY_PATH. It is never in the image.

USER node
EXPOSE 3000

# Liveness only: a database outage must not make the platform restart this.
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
  CMD wget -q -O /dev/null "http://127.0.0.1:${PORT:-3000}/health/live" || exit 1

# node is PID 1 and handles SIGTERM itself; npm would swallow it.
CMD ["node", "dist/index.js"]
