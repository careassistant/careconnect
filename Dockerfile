# syntax=docker/dockerfile:1
# check=error=true

# ── Stage 1: Compile libpostal ───────────────────────────────────
FROM ruby:3.3.7-slim AS libpostal-build

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      git cmake build-essential pkg-config \
      autoconf automake libtool libomp-dev && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

RUN git clone https://github.com/openvenues/libpostal /opt/libpostal && \
    cd /opt/libpostal && \
    ./bootstrap.sh && \
    ./configure --datadir=/usr/share/libpostal && \
    make -j$(nproc) && \
    make install && \
    ldconfig

# ── Stage 2: Build app ───────────────────────────────────────────
FROM ruby:3.3.7-slim AS build

COPY --from=libpostal-build /usr/local /usr/local
COPY --from=libpostal-build /usr/share/libpostal /usr/share/libpostal

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      build-essential git curl unzip \
      pkg-config autoconf automake libtool \
      libyaml-dev libpq-dev libopenblas-dev && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives && \
    ldconfig

# Download prebuilt libtorch CPU for amd64 (~1 GB, cached after first build)
RUN curl -fsSL \
      "https://download.pytorch.org/libtorch/cpu/libtorch-cxx11-abi-shared-with-deps-2.6.0%2Bcpu.zip" \
      -o /tmp/libtorch.zip && \
    unzip -q /tmp/libtorch.zip -d /opt && \
    rm /tmp/libtorch.zip

ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development"

RUN bundle config build.torch-rb --with-torch-dir=/opt/libtorch

WORKDIR /careconnect

COPY Gemfile Gemfile.lock ./
RUN bundle install --jobs 4 --retry 3
RUN bundle exec bootsnap precompile --gemfile

COPY . .
RUN bundle exec bootsnap precompile app/ lib/

RUN rm -rf \
    ~/.bundle/ \
    "${BUNDLE_PATH}"/ruby/*/cache \
    "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git

# ── Stage 3: Runtime ─────────────────────────────────────────────
FROM ruby:3.3.7-slim

COPY --from=libpostal-build /usr/local /usr/local
COPY --from=libpostal-build /usr/share/libpostal /usr/share/libpostal
COPY --from=build /opt/libtorch /opt/libtorch

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      curl libjemalloc2 libvips \
      libpq5 libopenblas0 && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives && \
    ldconfig

ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development" \
    XDG_CACHE_HOME=/careconnect/models

COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /careconnect /careconnect

WORKDIR /careconnect

RUN groupadd --system --gid 1000 careconnect && \
    useradd careconnect --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    mkdir -p models && \
    chown -R careconnect:careconnect db log storage tmp app/javascript models

USER 1000:1000

ENTRYPOINT ["/careconnect/bin/docker-entrypoint"]
EXPOSE 80
CMD ["./bin/rails", "server", "-p", "80"]
