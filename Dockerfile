# syntax=docker/dockerfile:1

# Backend API image. Built and pushed to GHCR by .github/workflows/deploy.yml;
# the VPS only pulls it. Local development still uses docker-compose.yml.

FROM node:22-alpine AS base
# Prisma checks the OpenSSL version to pick its engine binary.
RUN apk add --no-cache openssl
WORKDIR /app

# Compile TypeScript with the full dependency set.
FROM base AS build
COPY package.json package-lock.json ./
RUN npm ci
COPY prisma ./prisma
COPY tsconfig.json tsconfig.build.json ./
COPY src ./src
RUN npx prisma generate && npm run build

# Production dependencies only. The prisma CLI is a runtime dependency so a
# release can run `prisma migrate deploy` from this image.
FROM base AS prod-deps
COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force
COPY prisma ./prisma
RUN npx prisma generate

FROM base AS runtime
ENV NODE_ENV=production
COPY --from=prod-deps /app/node_modules ./node_modules
COPY package.json ./
COPY prisma ./prisma
COPY --from=build /app/dist ./dist
USER node
EXPOSE 3000
# Readiness, not liveness: the container only counts as healthy while it can
# reach Postgres, so a deploy whose backend can't use the database fails, and
# Traefik stops routing to it. The endpoint gives up on the database after 2s.
HEALTHCHECK --interval=5s --timeout=3s --start-period=30s --retries=3 \
  CMD wget -qO /dev/null http://127.0.0.1:3000/api/health/ready || exit 1
CMD ["node", "dist/server.js"]
