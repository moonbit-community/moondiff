# syntax=docker/dockerfile:1

FROM node:22-bookworm-slim AS build

ARG MOONBIT_VERSION=latest
ENV MOON_HOME=/opt/moon
ENV PATH="${MOON_HOME}/bin:${PATH}"

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl git \
    && rm -rf /var/lib/apt/lists/* \
    && curl -fsSL https://cli.moonbitlang.com/install/unix.sh -o /tmp/moon-install.sh \
    && bash /tmp/moon-install.sh "${MOONBIT_VERSION}" \
    && rm /tmp/moon-install.sh

# review-web/moon.work links the review app modules; moondiff comes from the registry.
WORKDIR /src
COPY review-web/package.json review-web/package-lock.json ./review-web/
RUN npm --prefix review-web ci --include=dev
COPY . .
# esbuild minifies the MoonBit frontend output in the build stage.
RUN moon -C review-web update && moon run --target wasm scripts/check-workspace.mbtx && npm run build

FROM debian:bookworm-slim AS runtime

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 moondiff \
    && useradd --uid 10001 --gid moondiff --no-create-home \
        --home-dir /var/lib/moondiff --shell /usr/sbin/nologin moondiff \
    && install -d -m 0700 -o moondiff -g moondiff /var/lib/moondiff

COPY --from=build /opt/moon/bin/moonrun /usr/local/bin/moonrun
WORKDIR /app
COPY --from=build /src/review-web/dist/moondiff-server.wasm ./moondiff-server.wasm
COPY --from=build /src/review-web/dist/static/ ./static/

ENV MOONDIFF_LISTEN=0.0.0.0:4173 \
    MOONDIFF_STATIC_DIR=/app/static \
    MOONDIFF_DATABASE=/var/lib/moondiff/moondiff.sqlite3

USER 10001:10001
EXPOSE 4173
VOLUME ["/var/lib/moondiff"]
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD ["sh", "-c", \
        "curl --noproxy '*' --fail --silent --show-error --max-time 3 \"http://localhost:${MOONDIFF_LISTEN##*:}/healthz\" || exit 1"]

ENTRYPOINT ["moonrun"]
CMD ["/app/moondiff-server.wasm"]
