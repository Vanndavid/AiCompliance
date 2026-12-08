# syntax=docker/dockerfile:1

# Frontend image: Vite builds the static app, nginx serves it behind Traefik.
# Built and pushed to GHCR by .github/workflows/deploy.yml.

FROM node:22-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
# Vite bakes VITE_* values into the bundle at build time, so they are build
# args here rather than runtime environment variables.
ARG VITE_API_BASE_URL
ARG VITE_ENABLE_DEMO_LOGIN=false
ENV VITE_API_BASE_URL=$VITE_API_BASE_URL \
    VITE_ENABLE_DEMO_LOGIN=$VITE_ENABLE_DEMO_LOGIN
RUN test -n "$VITE_API_BASE_URL" || { echo "VITE_API_BASE_URL build arg is required" >&2; exit 1; }
RUN npm run build

FROM nginx:stable-alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 80
