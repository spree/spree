import fs from 'node:fs'
import path from 'node:path'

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

// The `build:` block every stock development compose file carries, with or
// without the `dev` target older Dockerfiles lacked. Anchored: it is matched
// at the start of a block already found.
const STOCK_BUILD_BLOCK =
  /^([ \t]*)build:\n\1[ \t]+context: \S+\n\1[ \t]+dockerfile: Dockerfile\n(?:\1[ \t]+target: dev\n)?/

// Any `build:` key with its body: the long form with indented keys below it,
// or the short form with the context on the same line.
const BUILD_KEY = /^([ \t]*)build:[ \t]*(\S.*)?\n((?:(?:\1[ \t]+\S.*|[ \t]*)\n)*)/gm

/** Whether a compose file builds an image itself, rather than running a published one. */
export function composeBuildsImage(content: string): boolean {
  return /^\s*build\s*:/m.test(content)
}

/**
 * A development compose file switched from building the Rails app's
 * Dockerfile to running the base image's build variant, in every service
 * that builds it.
 *
 * `appContext` is the build context of the Rails app, relative to the compose
 * file (`.`, `server`). A block with another context builds another app and
 * is left alone; without `appContext`, every block is taken to build the
 * Rails app. Null when a block that builds the Rails app is not the stock
 * one: the thin Dockerfile has no `dev` target for it to build.
 */
export function composeOnBaseImage(
  content: string,
  line: string,
  appContext?: string,
): string | null {
  // Scanned with Unix line endings and a final newline, so a file saved with
  // CRLF, or one whose last line is unterminated, is read whole. What is
  // written back keeps the file's own endings.
  const crlf = content.includes('\r\n')
  const unterminated = content !== '' && !content.endsWith('\n')
  const text = content.replace(/\r\n/g, '\n') + (unterminated ? '\n' : '')
  const restore = (result: string) => {
    if (result === text) return content
    const trimmed = unterminated ? result.replace(/\n$/, '') : result
    return crlf ? trimmed.replace(/\n/g, '\r\n') : trimmed
  }

  let moved = text
  let from = 0
  for (;;) {
    BUILD_KEY.lastIndex = from
    const found = BUILD_KEY.exec(moved)
    if (!found) return restore(moved)

    const [, , inline, body] = found
    const context = buildContext(inline ?? body.match(/^[ \t]+context:[ \t]*(\S+)/m)?.[1])
    if (appContext !== undefined && context !== buildContext(appContext)) {
      from = found.index + found[0].length
      continue
    }

    const stock = moved.slice(found.index).match(STOCK_BUILD_BLOCK)
    // The stock block must be the whole block: any further key is the project's own.
    if (!stock || body.trimEnd() !== stock[0].replace(/^[ \t]*build:\n/, '').trimEnd()) return null

    moved = moveBuildBlock(moved, line, found.index, stock[0].length, stock[1])
    from = found.index
  }
}

// `./server/`, `"server"`, `./server/.` and `server` name one build context.
function buildContext(value: string | undefined): string {
  const unquoted = (value ?? '.').replace(/^["']|["']$/g, '')
  return path.posix.normalize(unquoted).replace(/\/+$/, '') || '.'
}

// Replaces the stock `build:` block at `start` with the base image, and makes
// the mapping it sits in (a service, or an anchor services share) a
// development container.
function moveBuildBlock(
  content: string,
  line: string,
  start: number,
  length: number,
  indent: string,
): string {
  const image = `${indent}image: ${BASE_IMAGE}:${line}-build\n`

  // The mapping reaches from the line that opens it (indented less) to the
  // next line indented less. Its other keys may sit above or below `build:`.
  const above = content.slice(0, start).split('\n')
  let first = above.length - 1
  while (first > 0 && belongsTo(indent, above[first - 1])) first--
  const head = above.slice(0, first).join('\n') + (first > 0 ? '\n' : '')
  const upper = above.slice(first).join('\n')

  const below = content.slice(start + length)
  const outdent = below.search(new RegExp(`^(?!${indent})[ \\t]*[^\\s#]`, 'm'))
  const lower = outdent === -1 ? below : below.slice(0, outdent)
  const rest = outdent === -1 ? '' : below.slice(outdent)

  const environment = new RegExp(`^${indent}environment:\\n`, 'm')
  // `environment:` may be a mapping (`KEY: value`) or a list (`- KEY=value`).
  const asList = new RegExp(`^${indent}environment:\\n(?:[ \\t]*(?:#.*)?\\n)*[ \\t]*-`, 'm').test(
    upper + lower,
  )

  // The old development image set these itself; the base image is built for
  // production, so the compose file has to.
  const development = [
    ['RAILS_ENV', 'development', 'development'],
    ['BUNDLE_DEPLOYMENT', '"0"', '0'],
    ['BUNDLE_WITHOUT', '""', ''],
  ]
    .filter(
      ([name]) => !new RegExp(`^${indent}[ \\t]+(?:-[ \\t]*)?${name}[:=]`, 'm').test(upper + lower),
    )
    .map(([name, value, bare]) =>
      asList ? `${indent}  - ${name}=${bare}\n` : `${indent}  ${name}: ${value}\n`,
    )
    .join('')

  const withVariables = (part: string) => part.replace(environment, (key) => key + development)
  if (environment.test(upper)) return head + withVariables(upper) + image + lower + rest
  if (environment.test(lower)) return head + upper + image + withVariables(lower) + rest
  const added = development ? `${indent}environment:\n${development}` : ''
  return head + upper + image + added + lower + rest
}

function belongsTo(indent: string, line: string): boolean {
  return line.trim() === '' || line.trimStart().startsWith('#') || line.startsWith(indent)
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
  /** Why the project was left alone, when it was. */
  skipped?: string
  /** True when the project is already on the base image and only its tag moves to a newer major. */
  lineOnly?: boolean
  /** The Dockerfile the move replaces, relative to the project. Its own steps are not carried over. */
  replaces?: string
}

const COMPOSE_FILES = ['docker-compose.dev.yml', 'docker-compose.yml']

/**
 * What moving a project's Docker build onto the base image of a Spree major
 * would write. It is all or nothing: the thin Dockerfile has no `dev` target,
 * so a compose file that still builds one must move with it. Nothing here can
 * tell whether the project added steps of its own to its Dockerfile, so the
 * plan names the file it replaces and the caller asks before writing. A
 * project already on the base image only has its tag moved when it reaches a
 * newer Spree major, so the image keeps matching the Spree it runs.
 */
export function planBaseImageMove(projectDir: string, apiDir: string, line: string): BaseImageMove {
  const nested = path.join(projectDir, apiDir)
  const appDir = fs.existsSync(path.join(nested, 'Gemfile')) ? nested : projectDir
  const relative = (file: string) => path.relative(projectDir, file) || path.basename(file)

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

  const appContext = path.relative(projectDir, appDir) || '.'
  const writes: BaseImageMove['writes'] = []
  for (const name of COMPOSE_FILES) {
    const file = path.join(projectDir, name)
    if (!fs.existsSync(file)) continue
    const compose = fs.readFileSync(file, 'utf-8')
    const moved = composeOnBaseImage(compose, line, appContext)
    if (moved === null) return { writes: [], skipped: `${name} has a build section of your own` }
    if (moved !== compose) writes.push({ file, content: moved })
  }

  writes.push({ file: dockerfile, content: projectDockerfile(line) })

  const gemfile = path.join(appDir, 'Gemfile')
  const rubyVersion = path.join(appDir, '.ruby-version')
  if (fs.existsSync(gemfile) && fs.existsSync(rubyVersion)) {
    const loosened = withLooseRubyPin(
      fs.readFileSync(gemfile, 'utf-8'),
      fs.readFileSync(rubyVersion, 'utf-8'),
    )
    if (loosened) writes.push({ file: gemfile, content: loosened })
  }

  return { writes, replaces: relative(dockerfile) }
}
