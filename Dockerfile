# syntax=docker/dockerfile:1
# check=error=true
# WARN: build phase
# -----------------------
ARG ECR_URI=342459433666.dkr.ecr.us-west-2.amazonaws.com
FROM $ECR_URI/careconnect/base AS build

COPY --from=342459433666.dkr.ecr.us-west-2.amazonaws.com/careconnect/libpostal /usr/local /usr/local
COPY --from=342459433666.dkr.ecr.us-west-2.amazonaws.com/careconnect/libpostal /usr/share/libpostal /usr/share/libpostal
COPY --from=342459433666.dkr.ecr.us-west-2.amazonaws.com/careconnect/libpostal /opt/libpostal /opt/libpostal
COPY --from=342459433666.dkr.ecr.us-west-2.amazonaws.com/careconnect/libtorch /opt/libtorch /opt/libtorch

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      build-essential git unzip curl \
      pkg-config autoconf automake \
      libyaml-dev \
      libpq-dev \
      libtool && \
    bundle config build.torch-rb --with-torch-dir=/opt/libtorch

# INFO: Rails app lives here
WORKDIR /careconnect

# INFO: Install application gems
COPY Gemfile Gemfile.lock ./
COPY vendor/cache vendor/cache
RUN bundle install --local --jobs 2 --retry 3
RUN bundle exec bootsnap precompile --gemfile

# INFO: Copy application code
COPY . .

# INFO: Precompile bootsnap code for faster boot times
RUN bundle exec bootsnap precompile app/ lib/

# WARN: assets:precompile happens in bin/deploy.sh
# # INFO: Precompiling assets for production without requiring secret RAILS_MASTER_KEY
# RUN --mount=type=secret,id=RAILS_MASTER_KEY \
#   RAILS_MASTER_KEY=$(cat /run/secrets/RAILS_MASTER_KEY) \
#   APARTMENT_DISABLE_INIT=true SECRET_KEY_BASE_DUMMY=1 CONNECT_TIMEOUT=1 ./bin/rails assets:precompile

# aws s3 sync --acl 'public-read' --quiet public/assets s3://${CDN_S3_BUCKET}/assets

RUN rm -rf \
  ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache \
  "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git \
  vendor/cache

# WARN: Final stage for app image
# -------------------------------
FROM $ECR_URI/careconnect/base

ENV XDG_CACHE_HOME=/careconnect/models

COPY --from=342459433666.dkr.ecr.us-west-2.amazonaws.com/careconnect/libpostal /usr/local /usr/local
COPY --from=342459433666.dkr.ecr.us-west-2.amazonaws.com/careconnect/libpostal /usr/share/libpostal /usr/share/libpostal
COPY --from=342459433666.dkr.ecr.us-west-2.amazonaws.com/careconnect/libpostal /opt/libpostal /opt/libpostal
COPY --from=342459433666.dkr.ecr.us-west-2.amazonaws.com/careconnect/libtorch /opt/libtorch /opt/libtorch
COPY --from=342459433666.dkr.ecr.us-west-2.amazonaws.com/careconnect/cached-model /careconnect/models /careconnect/models
COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /careconnect /careconnect

WORKDIR /careconnect

# INFO: Run and own only the runtime files as a non-root user for security
RUN groupadd --system --gid 1000 careconnect && \
    useradd careconnect --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    chown -R careconnect:careconnect db log storage tmp app/javascript 
USER 1000:1000

# INFO: Entrypoint prepares the database.
ENTRYPOINT ["/careconnect/bin/docker-entrypoint"]

# INFO: Start server via Thruster by default, this can be overwritten at runtime
EXPOSE 80
# CMD ["./bin/thrust", "./bin/rails", "server"]
CMD ["./bin/rails", "server", "-p", "80"]
