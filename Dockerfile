# syntax=docker/dockerfile:1

# Stage 1: Build standalone Web SPA (if web/package.json exists)
FROM node:22-bookworm-slim AS web-builder
WORKDIR /src
COPY . .
RUN mkdir -p /out/webdist && \
    cp -r /src/cmd/cineinsightd/webdist/. /out/webdist/ && \
    if [ -f /src/web/package.json ]; then \
      cd /src/web && \
      if [ -f package-lock.json ]; then npm ci; else npm install; fi && \
      npm run build && \
      rm -rf /out/webdist && \
      cp -r /src/web/dist /out/webdist; \
    fi

# Stage 2: Build headless Go daemon (pure Go, CGO_ENABLED=0)
FROM golang:1.24-bookworm AS go-builder
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY cmd ./cmd
COPY database ./database
COPY internal ./internal
COPY models ./models
COPY native ./native
COPY services ./services
COPY --from=web-builder /out/webdist ./cmd/cineinsightd/webdist
ARG TARGETOS=linux
ARG TARGETARCH=amd64
RUN CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
    go build -trimpath -ldflags="-s -w" -o /out/cineinsightd ./cmd/cineinsightd

# Stage 3: Minimal runtime image for fnOS / Linux NAS
FROM debian:bookworm-slim
RUN apt-get update && \
    apt-get install -y --no-install-recommends ca-certificates ffmpeg tzdata && \
    rm -rf /var/lib/apt/lists/* && \
    mkdir -p /data /media

COPY --from=go-builder /out/cineinsightd /usr/local/bin/cineinsightd

ENV HOME=/data \
    CINEINSIGHT_LISTEN=0.0.0.0:18090 \
    CINEINSIGHT_IOS_PORT=18445 \
    TZ=Asia/Shanghai

EXPOSE 18090 18445
VOLUME ["/data", "/media"]

ENTRYPOINT ["/usr/local/bin/cineinsightd"]
