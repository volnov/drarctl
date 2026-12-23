# The compiler image is pinned so the runtime libraries below keep matching the
# glibc the binary was linked against.
ARG CRYSTAL_VERSION=1.22.3

FROM crystallang/crystal:${CRYSTAL_VERSION} AS build

WORKDIR /src

# The CLI has no runtime shards; a dependency would need a shards install here.
COPY src ./src

ARG BUILD_COMMIT=""
ARG BUILD_DATE=""
RUN set -eu; \
    flags=""; \
    if [ -n "$BUILD_COMMIT" ]; then flags="$flags -Ddrar_commit=$BUILD_COMMIT"; fi; \
    if [ -n "$BUILD_DATE" ]; then flags="$flags -Ddrar_build_date=$BUILD_DATE"; fi; \
    crystal build --release $flags src/cli.cr -o /usr/local/bin/drarctl

FROM debian:bookworm-slim AS runtime

# The libraries the compiled binary links against, plus the CA bundle HTTPS
# needs. Keeping the list explicit keeps the image small.
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      ca-certificates \
      libgmp10 \
      libpcre2-8-0 \
      libssl3 \
      libzstd1 \
      zlib1g \
 && rm -rf /var/lib/apt/lists/*

RUN groupadd --gid 10001 drar \
 && useradd --uid 10001 --gid drar --create-home drar

COPY --from=build /usr/local/bin/drarctl /usr/local/bin/drarctl

USER drar
WORKDIR /home/drar

ENTRYPOINT ["drarctl"]
CMD ["--help"]
