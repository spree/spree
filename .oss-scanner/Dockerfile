# Build environment for Anthropic's OSS Scanner (https://github.com/anthropics/oss-scanner).
# The scanner builds this file with the repository as the build context, then studies the
# image with no network. Everything a test or a reproduction needs is fetched here.
#
# /src           the spree/spree checkout: every gem bundled, with its test app built on PostgreSQL
# /src/server    spree-starter running the checkout's gems, with a seeded development database
# /src/packages  the TypeScript packages, with node modules installed
#
# There is no init system in the container: run `spree-services-start` before anything
# that needs PostgreSQL. It is safe to run again.
#
#   cd /src/spree/core && bundle exec rspec spec/models/spree/state_spec.rb
#   cd /src/spree/api && bundle exec rspec spec/controllers/spree/api/v3/store/carts_controller_spec.rb
#   cd /src/server && bin/rails server -d -b 127.0.0.1 -p 3000
#   cd /src && pnpm --filter @spree/sdk test
#
# Check a change to this file with `tools/check spree` from the oss-scanner repository.
FROM ruby:4.0-trixie

# DB selects the pg gem in spree/common_spree_dependencies.rb and PostgreSQL in the test
# apps' database.yml, which also bakes in DB_HOST and DB_USERNAME.
ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    BUNDLE_JOBS=8 \
    BUNDLE_RETRY=3 \
    DB=postgres \
    DB_HOST=localhost \
    DB_USERNAME=postgres \
    CI=1 \
    TURBO_TELEMETRY_DISABLED=1

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates git curl build-essential pkg-config procps openssl \
      postgresql postgresql-contrib libpq-dev \
      libvips42t64 libyaml-dev \
    && rm -rf /var/lib/apt/lists/*

# A throwaway database: trust loopback connections, so the test apps and the starter connect
# as postgres with no password.
RUN sed -i -E 's/^(host[[:space:]]+all[[:space:]]+all[[:space:]]+(127\.0\.0\.1\/32|::1\/128)[[:space:]]+)[^[:space:]]+/\1trust/' \
      /etc/postgresql/*/main/pg_hba.conf

# Node comes from the official image, so Ruby's /usr/local stays as it is. Keep the major
# in step with .node-version.
COPY --from=node:26-trixie-slim /usr/local/bin/node /usr/local/bin/node
COPY --from=node:26-trixie-slim /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -s ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx

COPY .oss-scanner/bin/ /usr/local/bin/

# scanner contract: the checkout lives inside the image, at /src
COPY . /src
WORKDIR /src

# The repository's own .dockerignore leaves out packages/ and .git; Dockerfile.dockerignore
# next to this file replaces it. Fail here, with a reason, if a builder ignored that file.
RUN test -d packages && test -d docs \
    || { echo "packages/ or docs/ is missing from the build context: .oss-scanner/Dockerfile.dockerignore was not used"; exit 1; }

# Every gem has its own Gemfile and no committed lockfile, as in CI (.github/workflows/backend.yml).
RUN cd spree && for gem_dir in . core api emails dashboard mcp opentelemetry providers/*; do \
      echo "--- bundle install: spree/$gem_dir ---"; \
      (cd "$gem_dir" && bundle install) || exit 1; \
    done

# Each gem's test app (spec/dummy) and its test database. Built side by side, as in CI.
RUN spree-services-start \
    && (cd spree && ls -d core api emails dashboard mcp opentelemetry providers/* \
        | xargs -P "$(nproc)" -I{} spree-build-test-app {}) \
    && spree-services-stop

RUN npm install -g "pnpm@$(node -p "require('./package.json').packageManager.split('@')[1].split('+')[0]")" \
    && pnpm install --frozen-lockfile

# Built packages are what the dashboards, the SDKs and the CLI import from each other.
RUN pnpm build || echo "WARNING: pnpm build failed; the TypeScript packages are installed but not built"

# A running store: spree-starter on this checkout's gems, seeded with sample data. The starter
# is a separate repository that can be briefly out of step with main, so a failure here is
# reported and does not stop the build.
RUN spree-services-start \
    && (spree-build-server || { rm -rf /src/server; echo "WARNING: /src/server was not built; only the gems' test apps are available"; }) \
    && spree-services-stop

# Smoke-test the image without letting a failing test abort the build.
RUN spree-services-start \
    && ( (cd spree/core && bundle exec rspec spec/models/spree/state_spec.rb) \
         && (cd spree/api && bundle exec rspec spec/controllers/spree/api/v3/store/auth_controller_spec.rb) \
         || echo "WARNING: smoke tests reported failures" ) \
    && spree-services-stop
