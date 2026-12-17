# syntax=docker/dockerfile:1

# The Spree base image: the runtime every Spree production image ends on, and a
# build variant projects build and develop in. Neither holds gems, so one build
# serves every release of a Spree major. See docker/README.md.
#
#   docker build docker/base --target runtime -t ghcr.io/spree/spree-base:6
#   docker build docker/base --target build   -t ghcr.io/spree/spree-base:6-build

ARG RUBY_VERSION=4.0
ARG NODE_VERSION=26
# The pnpm the build variant carries. base-image.yml passes the version the
# repository root's package.json pins, so this default only serves a local
# `docker build`. Projects need not match it: pnpm reads a project's own
# `packageManager` pin and switches to that release.
ARG PNPM_VERSION=12.26.0
# The @spree/cli range of the line. base-image.yml passes the line's `cli`
# from lines.json; this default only serves a local `docker build`.
ARG SPREE_CLI_VERSION=^3.9.0

# Node is copied from the official image of the same Debian release rather
# than installed from a package repository: one binary, no extra apt source.
FROM docker.io/library/node:${NODE_VERSION}-trixie-slim AS node

# The `spree` CLI, for its operations commands inside the image. It is built
# into one file with no native dependencies, so the runtime needs only Node.
# base-image.yml puts a CLI packed from the checkout at spree-cli.tgz to prove
# unreleased CLI changes (edge and pull requests); otherwise it comes from npm.
# The image promises the CLI's direct mode, so a release without it fails the
# build: in direct mode such a release looks for a compose file instead of
# refusing `spree dev`.
FROM node AS cli
ARG SPREE_CLI_VERSION
COPY lines.json [s]pree-cli.tgz /tmp/cli/
RUN package="@spree/cli@${SPREE_CLI_VERSION}" && \
  if [ -f /tmp/cli/spree-cli.tgz ]; then package=/tmp/cli/spree-cli.tgz; fi && \
  echo "Installing the CLI from $package" && \
  npm install --global --prefix /opt/spree-cli --no-audit --no-fund "$package" && \
  rm -rf /root/.npm && \
  /opt/spree-cli/bin/spree --version && \
  { SPREE_CLI_RUNNER=direct /opt/spree-cli/bin/spree dev 2>&1 | grep -q "Run it on your machine" || \
    { echo "@spree/cli from $package has no direct mode. Use a release that has it." >&2; exit 1; }; }

FROM docker.io/library/ruby:${RUBY_VERSION}-slim-trixie AS runtime

ARG SPREE_LINE
LABEL org.opencontainers.image.source="https://github.com/spree/spree" \
  org.opencontainers.image.description="Spree base image: Ruby, Node and the system libraries a Spree app runs on"

WORKDIR /rails

# No postgresql-client: the pg gem vendors its own libpq, and Debian's client
# drags in about 70MB of perl and gnupg. The build variant adds it for psql.
#
# tzdata-legacy: since Debian 13 the time zone database's old names
# (Asia/Calcutta, Europe/Kiev, US/Eastern) live in their own package. Browsers
# still report some of them, and a store saved under one on an older image
# raised "Invalid Timezone" in every job that read its zone.
RUN apt-get update -qq && \
  apt-get install --no-install-recommends -y curl libjemalloc2 libvips tzdata-legacy && \
  ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so && \
  rm -rf /var/lib/apt/lists /var/cache/apt/archives

COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=cli /opt/spree-cli /opt/spree-cli

# SPREE_CLI_RUNNER=direct makes `spree migrate`, `spree task`, `spree upgrade`
# and the other operations commands run here, not through Docker Compose.
ENV PATH="/opt/spree-cli/bin:${PATH}" \
  SPREE_CLI_RUNNER="direct" \
  RAILS_ENV="production" \
  BUNDLE_DEPLOYMENT="1" \
  BUNDLE_PATH="/usr/local/bundle" \
  BUNDLE_WITHOUT="development:test" \
  LD_PRELOAD="/usr/local/lib/libjemalloc.so" \
  SPREE_BASE_LINE="${SPREE_LINE}" \
  SPREE_DASHBOARD_DIST_PATH="/rails/dashboard" \
  SPREE_SELLER_PANEL_DIST_PATH="/rails/seller-dashboard"

COPY --chmod=755 bin/spree-entrypoint /usr/local/bin/spree-entrypoint

RUN groupadd --system --gid 1000 rails && \
  useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
  chown rails:rails /rails
USER 1000:1000

ENTRYPOINT ["spree-entrypoint"]
EXPOSE 3000
CMD ["./bin/rails", "server", "-b", "0.0.0.0"]

FROM runtime AS build

USER root

RUN apt-get update -qq && \
  apt-get install --no-install-recommends -y build-essential git libpq-dev libyaml-dev pkg-config postgresql-client zlib1g-dev && \
  rm -rf /var/lib/apt/lists /var/cache/apt/archives

# pnpm is installed with npm, not enabled through Corepack: Node.js 25 and
# newer ship no Corepack, and the next Node.js LTS line is one of them. The
# installed pnpm honors each project's `packageManager` pin the way Corepack
# did, downloading that release on first use.
ARG PNPM_VERSION
COPY --from=node /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm && \
  ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx && \
  npm install --global --no-audit --no-fund "pnpm@${PNPM_VERSION}" && \
  rm -rf /root/.npm && \
  pnpm --version

# The CLI release line the stock dashboard and seller panel are taken from
# when a project has no apps/dashboard or apps/seller-dashboard of its own.
ARG SPREE_CLI_VERSION
ENV SPREE_CLI_VERSION="${SPREE_CLI_VERSION}"

COPY --chmod=755 bin/spree-image-build /usr/local/bin/spree-image-build

# Owned by the app user so a build, and the volumes a development container
# mounts over these paths, are writable without root.
RUN mkdir -p /rails/tmp /rails/storage && \
  chown -R rails:rails /rails "${BUNDLE_PATH}"
USER 1000:1000
