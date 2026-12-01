import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

/** The Spree base image every project Dockerfile and development container builds on. */
export const BASE_IMAGE = 'ghcr.io/spree/spree-base'

/**
 * The base image line for a Spree version: its major, because one base image
 * serves every release of a major. Undefined before 6.1, the first release a
 * base image was published for, and for a version that cannot be read.
 */
export function baseImageLine(version: string): string | undefined {
  const match = version.match(/^(\d+)\.(\d+)\./)
  if (!match) return undefined
  const [major, minor] = [Number(match[1]), Number(match[2])]
  if (major < 6 || (major === 6 && minor < 1)) return undefined
  return `${major}`
}

/** Whether a Dockerfile already builds on the base image. */
export function usesBaseImage(dockerfile: string): boolean {
  return /\bspree-image-build\b/.test(dockerfile)
}

/**
 * The Dockerfile a project builds its production image with. Kept identical
 * to docker/project/Dockerfile in the monorepo, the canonical copy.
 */
export function projectDockerfile(line: string): string {
  return `# syntax=docker/dockerfile:1

# Builds this project's production image on the Spree base image. The base
# holds Ruby, Node and the system libraries; \`spree-image-build\` installs the
# gems and builds the app and the dashboards. Rebuilding picks up the base's
# security fixes. To pin a build, set SPREE_BASE to a dated tag such as
# ${BASE_IMAGE}:${line}-202611160323.
#
# The build context is the project root of a create-spree-app project, or the
# Rails app itself in a bare clone of spree-starter.
ARG SPREE_BASE=${BASE_IMAGE}:${line}

FROM \${SPREE_BASE}-build AS build

# Gems first, in their own layer: a code change does not reinstall them.
# The Gemfile sits at the context root, or under server/ (backend/ in older
# projects). \`[s]erver\` is a wildcard, so a directory that is absent is skipped
# where a plain \`server/\` would fail the build.
COPY --chown=rails:rails Gemfile* .ruby-version* [s]erver/Gemfile* [s]erver/.ruby-version* [b]ackend/Gemfile* [b]ackend/.ruby-version* ./
RUN spree-image-build gems

COPY . /src
RUN spree-image-build app /src

FROM \${SPREE_BASE}

COPY --chown=rails:rails --from=build /usr/local/bundle /usr/local/bundle
COPY --chown=rails:rails --from=build /rails /rails
`
}

/** Whether a compose file builds an image itself, rather than running a published one. */
export function composeBuildsImage(content: string): boolean {
  return /^\s*build\s*:/m.test(content)
}

/**
 * The development compose file of a project on the base image. A copy of
 * docker/project/docker-compose.dev.yml in the monorepo, shipped in the CLI's
 * templates. `apiDir` is where the Rails app lives (`server`), or `.` for a
 * bare starter clone.
 */
export function projectDevCompose(line: string, apiDir: string): string {
  const here = path.dirname(fileURLToPath(import.meta.url))
  const file = [
    path.resolve(here, '../../templates/project/docker-compose.dev.yml'),
    path.resolve(here, 'templates/project/docker-compose.dev.yml'),
  ].find((candidate) => fs.existsSync(candidate))
  if (!file) throw new Error('The CLI ships no development compose template. Reinstall @spree/cli.')
  const content = fs
    .readFileSync(file, 'utf-8')
    .replace(/ghcr\.io\/spree\/spree-base:\d+-build/g, `${BASE_IMAGE}:${line}-build`)
  return apiDir === '.' ? content : content.replace('- .:/rails', `- ./${apiDir}:/rails`)
}

/**
 * Content whose base image references on an older Spree major point at `line`.
 * A tag pinned to one build (`6-202611160323`) is the project's choice and is
 * left alone. Null when nothing changes.
 */
export function onBaseImageLine(content: string, line: string): string | null {
  const moved = content.replace(
    /(ghcr\.io\/spree\/spree-base:)(\d+)(?=(?:-build)?["']?[ \t]*$)/gm,
    (match, image: string, tag: string) => (Number(tag) < Number(line) ? `${image}${line}` : match),
  )
  return moved === content ? null : moved
}

/**
 * A Gemfile whose exact Ruby pin (`ruby file: '.ruby-version'`) is loosened to
 * the minor: the base image decides the patch version, so a base rebuild that
 * moves it must not break the build. Null when there is nothing to loosen.
 */
export function withLooseRubyPin(gemfile: string, rubyVersion: string | undefined): string | null {
  const pin = /^ruby file: ['"]\.ruby-version['"][ \t]*$/m
  const minor = rubyVersion?.trim().match(/^(\d+\.\d+)\./)?.[1]
  if (!minor || !pin.test(gemfile)) return null
  return gemfile.replace(pin, `ruby '~> ${minor}.0'`)
}

export interface BaseImageMove {
  /** Files to write, in order. Empty when there is nothing to do. */
  writes: { file: string; content: string }[]
  /** True when the project is already on the base image and only its tag moves to a newer major. */
  lineOnly?: boolean
}

const COMPOSE_FILES = ['docker-compose.dev.yml', 'docker-compose.yml']

/**
 * What moving a project's Docker build onto the base image of a Spree major
 * would write. The Dockerfile and the development compose file are replaced
 * with the stock ones, and the Ruby pin is loosened; the caller asks first.
 * docker-compose.yml is replaced only when it builds an image (an ejected
 * project). A project already on the base image only has its tag moved when
 * it reaches a newer Spree major.
 */
export function planBaseImageMove(projectDir: string, apiDir: string, line: string): BaseImageMove {
  const nested = path.join(projectDir, apiDir)
  const appDir = fs.existsSync(path.join(nested, 'Gemfile')) ? nested : projectDir

  const dockerfile = path.join(appDir, 'Dockerfile')
  if (!fs.existsSync(dockerfile)) return { writes: [] }
  const current = fs.readFileSync(dockerfile, 'utf-8')

  if (usesBaseImage(current)) {
    const files = [dockerfile, ...COMPOSE_FILES.map((name) => path.join(projectDir, name))]
    const writes = files.flatMap((file) => {
      if (!fs.existsSync(file)) return []
      const content = onBaseImageLine(fs.readFileSync(file, 'utf-8'), line)
      return content ? [{ file, content }] : []
    })
    return writes.length > 0 ? { writes, lineOnly: true } : { writes }
  }

  const compose = projectDevCompose(line, path.relative(projectDir, appDir) || '.')
  const writes: BaseImageMove['writes'] = [{ file: dockerfile, content: projectDockerfile(line) }]
  for (const name of COMPOSE_FILES) {
    const file = path.join(projectDir, name)
    if (!fs.existsSync(file)) continue
    if (name === 'docker-compose.yml' && !composeBuildsImage(fs.readFileSync(file, 'utf-8')))
      continue
    writes.push({ file, content: compose })
  }

  const gemfile = path.join(appDir, 'Gemfile')
  const rubyVersion = path.join(appDir, '.ruby-version')
  if (fs.existsSync(gemfile) && fs.existsSync(rubyVersion)) {
    const loosened = withLooseRubyPin(
      fs.readFileSync(gemfile, 'utf-8'),
      fs.readFileSync(rubyVersion, 'utf-8'),
    )
    if (loosened) writes.push({ file: gemfile, content: loosened })
  }

  return { writes }
}
