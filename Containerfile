# syntax=docker/dockerfile:1.7

# torikomi - the file sink written in Guile Scheme
#
# SPDX-License-Identifier: MIT
# Copyright © Josep Bigorra <jjbigorra@gmail.com>

# The server as a self-contained image: the checkout, GNU Artanis and every
# Guile library the project pins, on Alpine Linux.  Nothing in the image comes
# from a Guix store or from the host it is built on: each library is fetched at
# the release this project pins, verified by its SHA-256, and installed into
# Guile's own site directory.  Alpine is a few megabytes and musl has no locale
# archive to install, so the image is the runtime and the application and
# little else.
#
# What a deployment owns is not in the image.  The files a deployment has sunk
# live in a state directory mounted at `/etc/torikomi` (see `compose.yaml`) and
# are linked into `/app/pub/tmp`, where the server writes and serves them.
# Everything else torikomi knows about itself is an environment variable -- see
# `(torikomi preferences)` -- passed to the container by whoever starts it.
#
#   podman build -t localhost/torikomi:latest .
#   maak container-build
#
# Both do the same thing; `maak container-build` also tags the image with the
# version the checkout would be released as.

FROM alpine:3.25 AS builder

ARG VERSION=dev

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    GUILE_SITE=/usr/share/guile/site/3.0 \
    GUILE_CCACHE=/usr/lib/guile/3.0/site-ccache \
    ACLOCAL_PATH=/usr/share/gettext/m4 \
    AUTOPOINT=true

WORKDIR /src

# guile and guile-dev carry aclocal's guile.m4 and pkg-config's guile-3.0.pc;
# gettext-dev carries the lib-link.m4 macro guile.m4 asks for, and ACLOCAL_PATH
# above names the directory Alpine installs it in;
# util-linux-misc is the `script` the Artanis Makefile compiles modules with;
# texinfo is the makeinfo guile-curl's `make` builds its manual with;
# nss and nspr are the shared libraries Artanis binds by FFI while it compiles.
# guile-json, guile-gcrypt and guile-readline come from Alpine's own packages.
RUN apk add --no-cache \
      build-base autoconf automake libtool pkgconf \
      guile guile-dev \
      guile-json guile-gcrypt guile-readline \
      curl-dev \
      nss nspr \
      gettext-dev util-linux-misc texinfo \
      bash tar gzip

# guile-curl: curl's bindings for Guile, which Artanis requires at configure
# time and `(torikomi torikomi)' fetches every sunk file with (`(curl)`).
# `AUTOPOINT=true` above skips the autopoint step of autoreconf: neither this
# project nor Artanis uses gettext, and autopoint refuses the
# build-aux/config.rpath their tarballs carry.
ADD https://github.com/spk121/guile-curl/archive/refs/tags/v0.9.tar.gz /tmp/guile-curl.tar.gz
RUN set -eu; \
    echo "d241f27c2a6d2ac768ce1ae64fd27e6854b34ace6ce35ce810fb41a2a7b20ed6  /tmp/guile-curl.tar.gz" \
      | sha256sum -c -; \
    mkdir -p /tmp/guile-curl; \
    tar xzf /tmp/guile-curl.tar.gz -C /tmp/guile-curl --strip-components=1; \
    cd /tmp/guile-curl; \
    autoreconf -vi; \
    ./configure --prefix=/usr; \
    make -j"$(nproc)"; \
    make install; \
    rm -rf /tmp/guile-curl /tmp/guile-curl.tar.gz

# guile-redis: Artanis' LPC backend imports it when the framework loads,
# whether or not the site enables LPC, and Alpine packages every other Guile
# library torikomi needs but this one.
ADD https://github.com/aconchillo/guile-redis/archive/refs/tags/2.2.0.tar.gz /tmp/guile-redis.tar.gz
RUN set -eu; \
    echo "3e757919508abc7dcd2964adaec32439fb45da62a70f76b1ca235fb9d36130d1  /tmp/guile-redis.tar.gz" \
      | sha256sum -c -; \
    mkdir -p /tmp/guile-redis; \
    tar xzf /tmp/guile-redis.tar.gz -C /tmp/guile-redis --strip-components=1; \
    install -d "$GUILE_SITE/redis"; \
    cp /tmp/guile-redis/redis.scm "$GUILE_SITE/redis.scm"; \
    cp -r /tmp/guile-redis/redis/. "$GUILE_SITE/redis/"; \
    rm -rf /tmp/guile-redis /tmp/guile-redis.tar.gz

# guile-uuid, which no distribution in reach packages, and which hygguile
# names the elements of a page with.
ADD https://github.com/jjba23/guile-uuid/archive/refs/tags/v0.9.1.tar.gz /tmp/guile-uuid.tar.gz
RUN set -eu; \
    echo "5185ef6c22d2d4c92b735292bc4f82c770b9f319ea026f8d56f9c0b73639e193  /tmp/guile-uuid.tar.gz" \
      | sha256sum -c -; \
    mkdir -p /tmp/guile-uuid; \
    tar xzf /tmp/guile-uuid.tar.gz -C /tmp/guile-uuid --strip-components=1; \
    install -d "$GUILE_SITE/uuid"; \
    cp -r /tmp/guile-uuid/uuid/. "$GUILE_SITE/uuid/"; \
    rm -rf /tmp/guile-uuid /tmp/guile-uuid.tar.gz

# The collection's libraries, at the releases `manifest.scm' pins.
ADD https://github.com/jjba23/hygguile/archive/refs/tags/v2.8.6.tar.gz /tmp/hygguile.tar.gz
ADD https://github.com/jjba23/kracht/archive/refs/tags/v0.3.8.tar.gz /tmp/kracht.tar.gz
RUN set -eu; \
    echo "a4903e4ae35289f6b514631ee9365f278ff805abb44d225a6f0acb1faa0da3e0  /tmp/hygguile.tar.gz" \
      | sha256sum -c -; \
    echo "3c46c4f06ee5f9e9e96bf310547c38248a205f3c0f20ee3bfa204acc9d5f0218  /tmp/kracht.tar.gz" \
      | sha256sum -c -; \
    for lib in hygguile kracht; do \
      mkdir -p "/tmp/$lib"; \
      tar xzf "/tmp/$lib.tar.gz" -C "/tmp/$lib" --strip-components=1; \
      install -d "$GUILE_SITE/$lib"; \
      cp -r "/tmp/$lib/src/$lib/." "$GUILE_SITE/$lib/"; \
      rm -rf "/tmp/$lib" "/tmp/$lib.tar.gz"; \
    done; \
    for lib in uuid hygguile kracht; do \
      cd "$GUILE_SITE"; \
      find "$lib" -name '*.scm' | while read -r file; do \
        mkdir -p "$GUILE_CCACHE/$(dirname "$file")"; \
        guild compile -L "$GUILE_SITE" \
          -o "$GUILE_CCACHE/${file%.scm}.go" "$GUILE_SITE/$file"; \
      done; \
    done; \
    guild compile -L "$GUILE_SITE" -o "$GUILE_CCACHE/redis.go" \
      "$GUILE_SITE/redis.scm"

# GNU Artanis, at the release Guix packages and `manifest.scm' installs.  The
# tarball carries no `-musl' in the build-aux/config.sub it was made with, so
# the current one is copied in from automake first.
ADD https://ftp.gnu.org/gnu/artanis/artanis-1.3.0.tar.gz /tmp/artanis.tar.gz
RUN set -eu; \
    echo "f1532564383fedb7dcd47c43c0b803ec126f66543c7fb6f7c9e64f0fa8979c99  /tmp/artanis.tar.gz" \
      | sha256sum -c -; \
    mkdir -p /tmp/artanis; \
    tar xzf /tmp/artanis.tar.gz -C /tmp/artanis --strip-components=1; \
    cd /tmp/artanis; \
    cp /usr/share/automake-*/config.sub /usr/share/automake-*/config.guess build-aux/; \
    ./configure --prefix=/usr; \
    make -j"$(nproc)"; \
    make install; \
    rm -rf /tmp/artanis /tmp/artanis.tar.gz

# ----------------------------------------------------------------------
# Runtime
# ----------------------------------------------------------------------

FROM alpine:3.25 AS runtime

ARG VERSION=dev

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    HOME=/tmp

LABEL org.opencontainers.image.title="torikomi" \
      org.opencontainers.image.description="The file sink written in Guile Scheme" \
      org.opencontainers.image.url="https://github.com/jjba23/torikomi" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.version="${VERSION}"

# What the programs the server is need: Guile itself, the libraries Alpine
# packages, the shared libraries the built extensions link against, and a
# bundle of certificates -- torikomi verifies the peer of every URL it fetches
# unless a deployment says otherwise.  musl carries C.UTF-8 and takes any other
# locale name as an alias of it, so there is no locale archive to install.
RUN apk add --no-cache \
      guile guile-json guile-gcrypt guile-readline \
      ca-certificates-bundle bash coreutils util-linux-misc \
      libltdl libcurl libgcrypt \
      nss nspr

COPY --from=builder /usr/share/guile/site /usr/share/guile/site
COPY --from=builder /usr/lib/guile /usr/lib/guile
COPY --from=builder /usr/bin/art /usr/bin/art
COPY --from=builder /etc/artanis /etc/artanis
RUN ldconfig

WORKDIR /app

COPY . /app

# Where a deployment's own files live, linked into the checkout where the
# server looks for them: the files it has sunk (`TORIKOMI_SINK_DIRECTORY'
# defaults to `pub/tmp') and the deployment's optional `env.scm', which ENTRY
# loads from the toplevel when it is there.  The links dangle until the state
# directory is mounted, and torikomi creates the sink directory itself on the
# first sink.  The checkout belongs to uid 1000, which is the user the container
# runs as: the server creates directories of its own under /app.  The mode is
# opened as well, because the ownership is the part a deployment can lose: a
# rootless Podman storage that untars this layer without its id mapping leaves
# /app owned by root while the modes it wrote are these, and a server that
# cannot `mkdir -p /app/sys/i18n/locale` never starts.  /app is this image's
# own copy, not the host's files, so a writable one costs nothing.
RUN set -eu; \
    rm -rf /app/pub/tmp /app/env.scm; \
    mkdir -p /app/pub; \
    ln -s /etc/torikomi/sunk /app/pub/tmp; \
    ln -s /etc/torikomi/env.scm /app/env.scm; \
    chown -R 1000:1000 /app; \
    chmod -R a+rwX /app

EXPOSE 50027

ENTRYPOINT ["art", "work", "-c", "conf/production.conf"]
