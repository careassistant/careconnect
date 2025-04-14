# syntax=docker/dockerfile:1
# check=error=true

# This Dockerfile is designed for production, not development. Use with Kamal or build'n'run by hand:
# docker build -t care_connect .
# docker run -d -p 80:80 -e RAILS_MASTER_KEY=<value from config/master.key> --name care_connect care_connect

# For a containerized dev environment, see Dev Containers: https://guides.rubyonrails.org/getting_started_with_devcontainer.html

# Make sure RUBY_VERSION matches the Ruby version in .ruby-version
ARG RUBY_VERSION=3.3.7
FROM ruby:$RUBY_VERSION-slim AS base

# WARN: Install base packages
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 libvips postgresql-client vim && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Set production environment
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development"

# WARN: Throw-away build stage to reduce size of final image
FROM base AS build

ENV LIBTORCH_URL="https://download.pytorch.org/libtorch/cpu/libtorch-cxx11-abi-shared-with-deps-2.6.0%2Bcpu.zip"

# INFO: Install packages needed to build gems
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libpq-dev pkg-config unzip && \
    curl -L $LIBTORCH_URL -o libtorch.zip && \
    unzip libtorch.zip -d /opt && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives /libtorch.zip && \
    bundle config build.torch-rb --with-torch-dir=/opt/libtorch

# INFO: Rails app lives here
WORKDIR /careconnect

# INFO: Install application gems
COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

# INFO: Copy application code
COPY . .

# INFO: Precompile bootsnap code for faster boot times
RUN bundle exec bootsnap precompile app/ lib/

# INFO: Precompiling assets for production without requiring secret RAILS_MASTER_KEY
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

# WARN: Final stage for app image
FROM base

# INFO: Copy built artifacts: gems, application
COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /careconnect /careconnect

# INFO: Run and own only the runtime files as a non-root user for security
RUN groupadd --system --gid 1000 careconnect && \
    useradd careconnect --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    chown -R careconnect:careconnect db log storage tmp
USER 1000:1000

# INFO: Entrypoint prepares the database.
ENTRYPOINT ["/careconnect/bin/docker-entrypoint"]

# INFO: Start server via Thruster by default, this can be overwritten at runtime
EXPOSE 80
CMD ["./bin/thrust", "./bin/rails", "server"]
