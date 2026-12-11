import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import {
  baseImageLine,
  composeDatabase,
  composeServices,
  planBaseImageMove,
  projectDevCompose,
  projectDockerfile,
  usesBaseImage,
  withLooseRubyPin,
} from '../src/lib/base-image.js'

describe('baseImageLine', () => {
  it('is the major of a Spree version', () => {
    expect(baseImageLine('6.1.0')).toBe('6')
    expect(baseImageLine('6.2.3')).toBe('6')
    expect(baseImageLine('6.1.0-rc.1')).toBe('6')
    expect(baseImageLine('7.0.0')).toBe('7')
  })

  it('is undefined before the first release with a base image', () => {
    expect(baseImageLine('6.0.4')).toBeUndefined()
    expect(baseImageLine('5.4.2')).toBeUndefined()
    expect(baseImageLine('not a version')).toBeUndefined()
  })
})

describe('projectDockerfile', () => {
  // docker/project/Dockerfile is the canonical copy; spree-starter ships it
  // and CI builds it. The one the CLI writes must not drift from it.
  it('matches the canonical Dockerfile in the monorepo', () => {
    const canonical = fs.readFileSync(
      path.resolve(__dirname, '../../../docker/project/Dockerfile'),
      'utf-8',
    )
    const line = canonical.match(/^ARG SPREE_BASE=ghcr\.io\/spree\/spree-base:(\S+)$/m)?.[1]
    expect(line).toBeDefined()
    expect(projectDockerfile(line as string)).toBe(canonical)
  })

  it('names the base image of the given major', () => {
    expect(projectDockerfile('7')).toContain('ARG SPREE_BASE=ghcr.io/spree/spree-base:7\n')
    expect(usesBaseImage(projectDockerfile('7'))).toBe(true)
  })
})

describe('withLooseRubyPin', () => {
  it('lets the base image decide the Ruby patch version', () => {
    const gemfile = "source 'https://rubygems.org'\nruby file: '.ruby-version'\n\ngem 'spree'\n"
    expect(withLooseRubyPin(gemfile, '4.0.9\n')).toBe(
      "source 'https://rubygems.org'\nruby '~> 4.0.0'\n\ngem 'spree'\n",
    )
  })

  it('is null when the Gemfile has no exact pin, or the version cannot be read', () => {
    expect(withLooseRubyPin("ruby '~> 4.0.0'\n", '4.0.9')).toBeNull()
    expect(withLooseRubyPin("ruby file: '.ruby-version'\n", undefined)).toBeNull()
    expect(withLooseRubyPin("ruby file: '.ruby-version'\n", 'ruby-head')).toBeNull()
  })
})

describe('projectDevCompose', () => {
  // docker/project/docker-compose.dev.yml is the canonical copy; spree-starter
  // ships it. The one the CLI writes must not drift from it.
  it('matches the canonical compose file in the monorepo', () => {
    const canonical = fs.readFileSync(
      path.resolve(__dirname, '../../../docker/project/docker-compose.dev.yml'),
      'utf-8',
    )
    expect(projectDevCompose('6', '.')).toBe(canonical)
  })

  it('names the given major and mounts the Rails app', () => {
    const compose = projectDevCompose('7', 'server')
    expect(compose).toContain('image: ghcr.io/spree/spree-base:7-build\n')
    expect(compose).toContain('- ./server:/rails\n')
    expect(compose).not.toContain('build:')
  })
})

// How every starter since 5.4.3.1 keeps the development database, which the
// stock compose file keeps the same way.
const STOCK_DATABASE = `  postgres:
    image: postgres:18-alpine
    environment:
      PGDATA: /var/lib/postgresql/18/docker
    volumes:
      - postgres_data:/var/lib/postgresql
`
const OWN_COMPOSE = `services:\n  web:\n    build: ./server\n${STOCK_DATABASE}`

describe('composeDatabase', () => {
  it('reads the Postgres major, the data volume mount and the data directory', () => {
    expect(composeDatabase(OWN_COMPOSE)).toBe(
      '18 /var/lib/postgresql /var/lib/postgresql/18/docker',
    )
    expect(composeDatabase(projectDevCompose('6', 'server'))).toBe(composeDatabase(OWN_COMPOSE))
  })

  it('is undefined for a file that runs no Postgres with a data volume', () => {
    expect(composeDatabase('services:\n  web:\n    build: ./server\n')).toBeUndefined()
    expect(composeDatabase('services:\n  db:\n    image: mysql:8\n')).toBeUndefined()
  })

  // Either one makes `postgres_data` another Docker volume than the stock file's.
  it('tells a project name and a volume with settings of its own apart', () => {
    const stock = composeDatabase(OWN_COMPOSE)

    expect(composeDatabase(`name: shop\n${OWN_COMPOSE}`)).not.toBe(stock)
    expect(
      composeDatabase(`${OWN_COMPOSE}volumes:\n  postgres_data:\n    external: true\n`),
    ).not.toBe(stock)
    expect(composeDatabase(`${OWN_COMPOSE}volumes:\n  postgres_data:\n  storage_data:\n`)).toBe(
      stock,
    )
  })

  it('ignores a commented-out service', () => {
    expect(composeDatabase('  # image: postgres:17\n  #   - postgres_data:/data\n')).toBeUndefined()
  })
})

describe('composeServices', () => {
  it('lists the services, whatever the indentation, and leaves out commented ones', () => {
    expect(composeServices(OWN_COMPOSE)).toEqual(['web', 'postgres'])
    expect(composeServices(projectDevCompose('6', 'server'))).toEqual([
      'postgres',
      'mailpit',
      'web',
    ])
    expect(
      composeServices(
        'x-app: &app\n    image: a\nservices:\n    web:\n        build: .\n    # redis:\n    worker:\nvolumes:\n    data:\n',
      ),
    ).toEqual(['web', 'worker'])
  })
})

describe('planBaseImageMove', () => {
  let projectDir: string

  beforeEach(() => {
    projectDir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-base-image-'))
    fs.mkdirSync(path.join(projectDir, 'server'))
    fs.writeFileSync(path.join(projectDir, 'server', 'Dockerfile'), 'FROM ruby AS dev\n')
    fs.writeFileSync(path.join(projectDir, 'server', 'Gemfile'), "ruby file: '.ruby-version'\n")
    fs.writeFileSync(path.join(projectDir, 'server', '.ruby-version'), '4.0.9\n')
    fs.writeFileSync(path.join(projectDir, 'docker-compose.dev.yml'), OWN_COMPOSE)
    fs.writeFileSync(
      path.join(projectDir, 'docker-compose.yml'),
      'services:\n  web:\n    image: ghcr.io/spree/spree:latest\n',
    )
  })

  afterEach(() => {
    fs.rmSync(projectDir, { recursive: true, force: true })
  })

  const written = (move: ReturnType<typeof planBaseImageMove>) =>
    move.writes.map(({ file }) => path.relative(projectDir, file))

  it('replaces the Dockerfile and the development compose file, and loosens the Ruby pin', () => {
    const move = planBaseImageMove(projectDir, 'server', '6')

    expect(written(move)).toEqual(['server/Dockerfile', 'docker-compose.dev.yml', 'server/Gemfile'])
    expect(move.writes[0].content).toBe(projectDockerfile('6'))
    expect(move.writes[1].content).toBe(projectDevCompose('6', 'server'))
  })

  it('also replaces docker-compose.yml when it builds an image', () => {
    fs.writeFileSync(path.join(projectDir, 'docker-compose.yml'), OWN_COMPOSE)

    expect(written(planBaseImageMove(projectDir, 'server', '6'))).toContain('docker-compose.yml')
  })

  // Starters before 5.4.3.1 mounted the volume at the data directory itself:
  // the stock file would start an empty database on the same volume.
  it('writes nothing when a compose file mounts the database volume elsewhere', () => {
    const file = path.join(projectDir, 'docker-compose.yml')
    fs.writeFileSync(
      file,
      OWN_COMPOSE.replace(
        'postgres_data:/var/lib/postgresql',
        'postgres_data:/var/lib/postgresql/data',
      ),
    )

    expect(planBaseImageMove(projectDir, 'server', '6')).toEqual({
      writes: [],
      blocked: { file, reason: expect.stringContaining('development database') },
    })
  })

  it('writes nothing when the database has credentials of its own', () => {
    const file = path.join(projectDir, 'docker-compose.dev.yml')
    fs.writeFileSync(
      file,
      OWN_COMPOSE.replace('PGDATA:', 'POSTGRES_PASSWORD: secret\n      PGDATA:'),
    )

    expect(planBaseImageMove(projectDir, 'server', '6').blocked?.file).toBe(file)
  })

  // Starters before 5.6 ran a Sidekiq worker and Redis beside the app.
  it('writes nothing when a compose file runs services the stock one does not, and names them', () => {
    const file = path.join(projectDir, 'docker-compose.dev.yml')
    fs.writeFileSync(
      file,
      `${OWN_COMPOSE}  redis:\n    image: redis:7-alpine\n  worker:\n    build: ./server\n`,
    )

    expect(planBaseImageMove(projectDir, 'server', '6')).toEqual({
      writes: [],
      blocked: { file, reason: expect.stringContaining('(redis, worker)') },
    })
  })

  it('writes nothing when a compose file runs another Postgres major, or no Postgres', () => {
    const file = path.join(projectDir, 'docker-compose.dev.yml')
    fs.writeFileSync(file, OWN_COMPOSE.replace('postgres:18-alpine', 'postgres:17-alpine'))
    expect(planBaseImageMove(projectDir, 'server', '6')).toEqual({
      writes: [],
      blocked: { file, reason: expect.stringContaining('development database') },
    })

    fs.writeFileSync(file, 'services:\n  web:\n    build: ./server\n  db:\n    image: mysql:8\n')
    expect(planBaseImageMove(projectDir, 'server', '6')).toEqual({
      writes: [],
      blocked: { file, reason: expect.stringContaining('development database') },
    })
  })

  it('does nothing for a project already on the base image', () => {
    fs.writeFileSync(path.join(projectDir, 'server', 'Dockerfile'), projectDockerfile('6'))

    expect(planBaseImageMove(projectDir, 'server', '6')).toEqual({ writes: [] })
  })

  it('does nothing without a Dockerfile', () => {
    fs.rmSync(path.join(projectDir, 'server', 'Dockerfile'))

    expect(planBaseImageMove(projectDir, 'server', '6')).toEqual({ writes: [] })
  })

  it('finds the Rails app at the root of a bare starter clone', () => {
    fs.rmSync(path.join(projectDir, 'server'), { recursive: true })
    fs.writeFileSync(path.join(projectDir, 'Dockerfile'), 'FROM ruby AS dev\n')
    fs.writeFileSync(path.join(projectDir, 'Gemfile'), "gem 'spree'\n")

    const move = planBaseImageMove(projectDir, 'server', '6')

    expect(written(move)).toEqual(['Dockerfile', 'docker-compose.dev.yml'])
    expect(move.writes[1].content).toContain('- .:/rails\n')
  })
})

describe('planBaseImageMove, for a project already on the base image', () => {
  let projectDir: string

  beforeEach(() => {
    projectDir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-base-image-line-'))
    fs.mkdirSync(path.join(projectDir, 'server'))
    fs.writeFileSync(path.join(projectDir, 'server', 'Gemfile'), "gem 'spree'\n")
    fs.writeFileSync(path.join(projectDir, 'server', 'Dockerfile'), projectDockerfile('6'))
    fs.writeFileSync(
      path.join(projectDir, 'docker-compose.yml'),
      'services:\n  web:\n    image: ghcr.io/spree/spree-base:6-build\n    volumes:\n      - ./server:/rails\n',
    )
  })

  afterEach(() => fs.rmSync(projectDir, { recursive: true, force: true }))

  it('leaves it alone, also on a newer Spree major', () => {
    expect(planBaseImageMove(projectDir, 'server', '6')).toEqual({ writes: [] })
    expect(planBaseImageMove(projectDir, 'server', '7')).toEqual({ writes: [] })
  })
})
