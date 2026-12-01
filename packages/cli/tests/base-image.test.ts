import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import {
  baseImageLine,
  onBaseImageLine,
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

describe('planBaseImageMove', () => {
  let projectDir: string

  beforeEach(() => {
    projectDir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-base-image-'))
    fs.mkdirSync(path.join(projectDir, 'server'))
    fs.writeFileSync(path.join(projectDir, 'server', 'Dockerfile'), 'FROM ruby AS dev\n')
    fs.writeFileSync(path.join(projectDir, 'server', 'Gemfile'), "ruby file: '.ruby-version'\n")
    fs.writeFileSync(path.join(projectDir, 'server', '.ruby-version'), '4.0.9\n')
    fs.writeFileSync(
      path.join(projectDir, 'docker-compose.dev.yml'),
      'services:\n  web:\n    build: ./server\n',
    )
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
    fs.writeFileSync(
      path.join(projectDir, 'docker-compose.yml'),
      'services:\n  web:\n    build: ./server\n',
    )

    expect(written(planBaseImageMove(projectDir, 'server', '6'))).toContain('docker-compose.yml')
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

describe('onBaseImageLine', () => {
  it('moves tags of an older Spree major, in Dockerfiles and compose files', () => {
    expect(onBaseImageLine(projectDockerfile('6'), '7')).toBe(
      projectDockerfile('7').replace('spree-base:7-202611160323', 'spree-base:6-202611160323'),
    )
    expect(onBaseImageLine('    image: ghcr.io/spree/spree-base:6-build\n', '7')).toBe(
      '    image: ghcr.io/spree/spree-base:7-build\n',
    )
  })

  it('leaves a pinned build, the same major and a newer major alone', () => {
    expect(
      onBaseImageLine('ARG SPREE_BASE=ghcr.io/spree/spree-base:6-202611160323\n', '7'),
    ).toBeNull()
    expect(onBaseImageLine(projectDockerfile('7'), '7')).toBeNull()
    expect(onBaseImageLine('image: ghcr.io/spree/spree-base:8-build\n', '7')).toBeNull()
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

  // The build refuses a base image older than the project's Spree.
  it('moves the tag when the project moves to a newer Spree major', () => {
    const move = planBaseImageMove(projectDir, 'server', '7')

    expect(move.lineOnly).toBe(true)
    expect(move.writes.map(({ file }) => path.relative(projectDir, file))).toEqual([
      'server/Dockerfile',
      'docker-compose.yml',
    ])
    expect(move.writes[0].content).toContain('ARG SPREE_BASE=ghcr.io/spree/spree-base:7\n')
    expect(move.writes[1].content).toContain('image: ghcr.io/spree/spree-base:7-build\n')
  })

  it('does nothing on the same major', () => {
    expect(planBaseImageMove(projectDir, 'server', '6')).toEqual({ writes: [] })
  })
})
