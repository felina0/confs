# syntax=docker/dockerfile:1
# MIGRATION NOTE: v2's URL was mangled (no repo path or version); this is the
# upstream release. v2 skipped the install if the base had vale; this layer
# replaces /usr/local/bin/vale.
# Vale's release files call amd64 "64-bit".
FROM --platform=$BUILDPLATFORM alpine:3 AS base-amd64
ENV VALE_ARCH=64-bit
FROM --platform=$BUILDPLATFORM alpine:3 AS base-arm64
ENV VALE_ARCH=arm64

# ADD, not wget: BuildKit fetches it, so the builder's proxy and CA apply.
FROM base-${TARGETARCH} AS build
ARG VALE_VERSION
ADD https://github.com/vale-cli/vale/releases/download/v${VALE_VERSION}/vale_${VALE_VERSION}_Linux_${VALE_ARCH}.tar.gz /tmp/
ADD https://github.com/vale-cli/vale/releases/download/v${VALE_VERSION}/vale_${VALE_VERSION}_checksums.txt /tmp/
# Checksums come from the same release, so they catch corruption, not a
# compromised release; pin the hashes here if that matters.
RUN set -eu; \
    cd /tmp; \
    grep " vale_${VALE_VERSION}_Linux_${VALE_ARCH}.tar.gz\$" "vale_${VALE_VERSION}_checksums.txt" | sha256sum -c -; \
    mkdir -p /out/usr/local/bin; \
    tar -xzf "vale_${VALE_VERSION}_Linux_${VALE_ARCH}.tar.gz" -C /out/usr/local/bin vale

FROM scratch
COPY --from=build /out /
