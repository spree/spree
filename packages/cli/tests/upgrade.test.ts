import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { Command } from 'commander'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

vi.mock('execa', () => ({ execa: vi.fn() }))
vi.mock('../src/commands/init.js', () => ({ waitForHealthy: vi.fn(async () => undefined) }))

const LINE = vi.hoisted(() => ({
  packages: [
    '@spree/sdk',
    '@spree/admin-sdk',
    '@spree/dashboard',
    '@spree/dashboard-core',
    '@spree/dashboard-ui',
  ],
  version: '6.0.0-rc.7',
}))

vi.mock('../src/lib/release-line', async (importOriginal) => ({
  ...(await importOriginal<typeof import('../src/lib/release-line')>()),
  RELEASE_LINE: LINE,
}))

let projectDir: string

vi.mock('../src/context', async (importOriginal) => ({
  ...(await importOriginal<typeof import('../src/context')>()),
  detectProject: () => ({ mode: 'docker', projectDir, port: 3000 }),
}))

const packageManager = vi.hoisted(() => ({ name: 'pnpm' }))

vi.mock('../src/commands/add', () => ({
  APP_DIRS: ['dashboard'],
  detectPackageManager: () => packageManager.name,
  generateRouteTree: vi.fn(),
}))

vi.mock('@clack/prompts', () => ({
  log: { step: vi.fn(), info: vi.fn(), warn: vi.fn(), success: vi.fn() },
  note: vi.fn(),
  spinner: () => ({ start: vi.fn(), stop: vi.fn() }),
  confirm: vi.fn(),
  isCancel: () => false,
  cancel: vi.fn(),
}))

import * as p from '@clack/prompts'
import * as prompts from '@clack/prompts'
import { execa } from 'execa'
import { waitForHealthy } from '../src/commands/init.js'
import {
  detectSpreeGems,
  detectSpreePackages,
  isExactVersion,
  moveToBaseImage,
  moveToReleaseLine,
  packageAddArgs,
  packageDedupeArgs,
  packageUpdateArgs,
  registerUpgradeCommand,
  scheduledJobsAdvisory,
  sdkAdvisory,
} from '../src/commands/upgrade'
import { isOlderVersion, npmVersionOf, releaseLineFor } from '../src/lib/release-line'

describe('npmVersionOf', () => {
  it('spells gem versions the way the packages are published', () => {
    expect(npmVersionOf('6.0.0.rc7')).toBe('6.0.0-rc.7')
    expect(npmVersionOf('6.0.0.rc10')).toBe('6.0.0-rc.10')
    expect(npmVersionOf('6.0.0.beta1')).toBe('6.0.0-beta.1')
    expect(npmVersionOf('6.0.0.alpha')).toBe('6.0.0-alpha')
    expect(npmVersionOf('6.1.2')).toBe('6.1.2')
    expect(npmVersionOf('6.0')).toBeUndefined()
  })
})

describe('releaseLineFor', () => {
  it('follows the server version, older or newer than the built-in line', () => {
    expect(releaseLineFor('6.0.0.rc8', LINE)).toEqual({ ...LINE, version: '6.0.0-rc.8' })
    expect(releaseLineFor('6.0.0.rc6', LINE)).toEqual({ ...LINE, version: '6.0.0-rc.6' })
  })

  it('moves nothing for a server from before the packages shared its version', () => {
    expect(releaseLineFor('5.6.2', LINE)).toEqual({ packages: [], version: '5.6.2' })
  })

  it('keeps the built-in line for a version it cannot read', () => {
    expect(releaseLineFor('main', LINE)).toBe(LINE)
  })
})

describe('sdkAdvisory', () => {
  const tempDirs: string[] = []

  function makeTempDir(): string {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-cli-upgrade-test-'))
    tempDirs.push(dir)
    return dir
  }

  afterEach(() => {
    for (const dir of tempDirs) {
      fs.rmSync(dir, { recursive: true, force: true })
    }
    tempDirs.length = 0
  })

  function writeStorefrontPackageJson(dir: string, pkg: object): void {
    const storefrontDir = path.join(dir, 'apps', 'storefront')
    fs.mkdirSync(storefrontDir, { recursive: true })
    fs.writeFileSync(path.join(storefrontDir, 'package.json'), JSON.stringify(pkg))
  }

  it('names the declared @spree/sdk version when the storefront uses it', () => {
    const dir = makeTempDir()
    writeStorefrontPackageJson(dir, { dependencies: { '@spree/sdk': '^6.0.0-rc.5' } })

    expect(sdkAdvisory(dir, LINE)).toBe(
      'Update @spree/sdk in apps/storefront (currently ^6.0.0-rc.5) to the release matching the new Spree version',
    )
  })

  it('names the exact range when the storefront is on an SDK line older than Spree 6', () => {
    const dir = makeTempDir()
    writeStorefrontPackageJson(dir, { dependencies: { '@spree/sdk': '^2.0.0-rc.5' } })

    expect(sdkAdvisory(dir, LINE)).toBe(
      'Update @spree/sdk in apps/storefront from ^2.0.0-rc.5 to ^6.0.0-rc.7: from Spree 6.0 the SDK shares the Spree version',
    )
  })

  it('finds @spree/sdk in devDependencies too', () => {
    const dir = makeTempDir()
    writeStorefrontPackageJson(dir, { devDependencies: { '@spree/sdk': '6.1.0' } })

    expect(sdkAdvisory(dir, LINE)).toContain('currently 6.1.0')
  })

  it('falls back to generic advice without a storefront', () => {
    const dir = makeTempDir()

    expect(sdkAdvisory(dir)).toBe(
      'Update @spree/sdk in any storefront or integration consuming the API',
    )
  })

  it('falls back to generic advice when the storefront does not use the SDK', () => {
    const dir = makeTempDir()
    writeStorefrontPackageJson(dir, { dependencies: { next: '^15.0.0' } })

    expect(sdkAdvisory(dir)).toContain('any storefront or integration')
  })

  it('falls back to generic advice on unparseable package.json', () => {
    const dir = makeTempDir()
    const storefrontDir = path.join(dir, 'apps', 'storefront')
    fs.mkdirSync(storefrontDir, { recursive: true })
    fs.writeFileSync(path.join(storefrontDir, 'package.json'), '{ not json')

    expect(sdkAdvisory(dir)).toContain('any storefront or integration')
  })
})

describe('scheduledJobsAdvisory', () => {
  let dir: string

  beforeEach(() => {
    dir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-cli-schedule-test-'))
  })

  afterEach(() => {
    fs.rmSync(dir, { recursive: true, force: true })
  })

  it('asks an ejected project on Spree 6.1 to review what was added, and everyone else to compare', () => {
    const current = { packages: [], version: '6.1.0' }
    fs.writeFileSync(path.join(dir, 'docker-compose.yml'), 'services:\n  web:\n    image: spree\n')
    expect(scheduledJobsAdvisory(dir, current)).toMatch(/^Compare/)

    fs.writeFileSync(path.join(dir, 'docker-compose.yml'), 'services:\n  web:\n    build: .\n')
    expect(scheduledJobsAdvisory(dir, current)).toMatch(/^Review/)
    expect(scheduledJobsAdvisory(dir, { packages: [], version: '6.1.0-rc.1' })).toMatch(/^Review/)
    expect(scheduledJobsAdvisory(dir, { packages: [], version: '6.0.7' })).toMatch(/^Compare/)
    // After a single step the server's version is not known, so nothing is claimed.
    expect(scheduledJobsAdvisory(dir)).toMatch(/^Compare/)
  })
})

describe('detectSpreeGems', () => {
  const mockExeca = vi.mocked(execa)
  afterEach(() => mockExeca.mockReset())

  // detectSpreeGems goes through dockerComposeCapture, which probes the web
  // container first (`compose ps`) — route the probe to "running" so the
  // command call itself drives each scenario.
  function routeBundleList(command: () => Promise<{ stdout: string }>): void {
    mockExeca.mockImplementation((async (_cmd: string, args: string[]) => {
      if (args.includes('ps')) return { stdout: 'running' }
      return command()
    }) as never)
  }

  it('parses spree gem names from bundle list output', async () => {
    routeBundleList(async () => ({ stdout: 'spree\nspree_core\nspree_api\nrails\n' }))
    await expect(detectSpreeGems('/proj')).resolves.toEqual(['spree', 'spree_core', 'spree_api'])
  })

  it('returns [] when bundle is healthy but resolves no spree gems', async () => {
    routeBundleList(async () => ({ stdout: 'rails\npg\n' }))
    await expect(detectSpreeGems('/proj')).resolves.toEqual([])
  })

  it('runs bundle install and lists again when the bundle is out of sync', async () => {
    let listCalls = 0
    const calls: string[] = []
    mockExeca.mockImplementation((async (_cmd: string, args: string[]) => {
      if (args.includes('ps')) return { stdout: 'running' }
      if (args.includes('list')) {
        listCalls += 1
        if (listCalls === 1)
          throw Object.assign(new Error('x'), {
            exitCode: 1,
            stderr: 'The git source https://github.com/spree/spree.git is not yet checked out.',
          })
        return { stdout: 'spree\nspree_core\n' }
      }
      calls.push(args.join(' '))
      return { stdout: '' }
    }) as never)

    await expect(detectSpreeGems('/proj')).resolves.toEqual(['spree', 'spree_core'])
    expect(calls).toEqual(['compose exec web bundle install'])
  })

  it('throws with the bundler error when listing still fails after bundle install', async () => {
    mockExeca.mockImplementation((async (_cmd: string, args: string[]) => {
      if (args.includes('ps')) return { stdout: 'running' }
      if (args.includes('install')) return { stdout: '' }
      throw Object.assign(new Error('x'), { exitCode: 1, stderr: 'Could not find gem spree_core' })
    }) as never)
    await expect(detectSpreeGems('/proj')).rejects.toThrow(/even after reinstalling/)
    await expect(detectSpreeGems('/proj')).rejects.toThrow(/Could not find gem spree_core/)
  })
})

describe('detectSpreePackages', () => {
  const dirs: string[] = []
  afterEach(() => {
    for (const dir of dirs) fs.rmSync(dir, { recursive: true, force: true })
    dirs.length = 0
  })

  function withPackageJson(pkg: object | string): string {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-cli-packages-test-'))
    dirs.push(dir)
    fs.writeFileSync(
      path.join(dir, 'package.json'),
      typeof pkg === 'string' ? pkg : JSON.stringify(pkg),
    )
    return dir
  }

  it('lists registry-resolved @spree/* packages from both dependency groups', () => {
    const dir = withPackageJson({
      dependencies: { '@spree/dashboard': '^1.0.0-beta.8', react: '^19.2.6' },
      devDependencies: { '@spree/cli': '~3.1.0', '@spree/docs': 'latest' },
    })
    expect(detectSpreePackages(dir)).toEqual([
      { name: '@spree/dashboard', spec: '^1.0.0-beta.8', dev: false },
      { name: '@spree/cli', spec: '~3.1.0', dev: true },
      { name: '@spree/docs', spec: 'latest', dev: true },
    ])
  })

  it('lists exact versions too', () => {
    const dir = withPackageJson({ dependencies: { '@spree/dashboard': '6.0.0-rc.6' } })
    expect(detectSpreePackages(dir)).toEqual([
      { name: '@spree/dashboard', spec: '6.0.0-rc.6', dev: false },
    ])
  })

  it('leaves local and git specs alone', () => {
    const dir = withPackageJson({
      dependencies: {
        '@spree/dashboard': 'workspace:^',
        '@spree/dashboard-core': 'file:../dashboard-core',
        '@spree/admin-sdk': 'github:spree/spree#main',
      },
    })
    expect(detectSpreePackages(dir)).toEqual([])
  })

  it('returns [] without a readable package.json', () => {
    expect(detectSpreePackages(withPackageJson('{ not json'))).toEqual([])
    expect(detectSpreePackages('/nonexistent')).toEqual([])
  })
})

describe('moveToReleaseLine', () => {
  let dir: string
  beforeEach(() => {
    dir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-cli-release-line-test-'))
  })
  afterEach(() => fs.rmSync(dir, { recursive: true, force: true }))

  function writePackageJson(source: string): void {
    fs.writeFileSync(path.join(dir, 'package.json'), source)
  }

  function readPackageJson(): string {
    return fs.readFileSync(path.join(dir, 'package.json'), 'utf-8')
  }

  it('moves packages released with Spree off older lines, keeping the formatting', () => {
    writePackageJson(
      [
        '{',
        '    "dependencies": {',
        '        "@spree/dashboard": "^1.0.0-rc.7",',
        '        "@spree/dashboard-core": ">=0.13.1 <2.0.0",',
        '        "react": "^19.2.6"',
        '    },',
        '    "devDependencies": { "@spree/admin-sdk": "~1.0.0", "@spree/cli": "^3.4.1" }',
        '}',
        '',
      ].join('\n'),
    )

    expect(moveToReleaseLine(dir, LINE)).toEqual([
      { name: '@spree/dashboard', from: '^1.0.0-rc.7', to: '^6.0.0-rc.7' },
      { name: '@spree/dashboard-core', from: '>=0.13.1 <2.0.0', to: '^6.0.0-rc.7' },
      { name: '@spree/admin-sdk', from: '~1.0.0', to: '^6.0.0-rc.7' },
    ])
    expect(readPackageJson()).toBe(
      [
        '{',
        '    "dependencies": {',
        '        "@spree/dashboard": "^6.0.0-rc.7",',
        '        "@spree/dashboard-core": "^6.0.0-rc.7",',
        '        "react": "^19.2.6"',
        '    },',
        '    "devDependencies": { "@spree/admin-sdk": "^6.0.0-rc.7", "@spree/cli": "^3.4.1" }',
        '}',
        '',
      ].join('\n'),
    )
  })

  it('leaves current, exact, tagged and local specs alone', () => {
    const source = JSON.stringify({
      dependencies: {
        '@spree/dashboard': '^6.0.0-rc.5',
        '@spree/dashboard-ui': '1.0.0-rc.5',
        '@spree/dashboard-core': 'next',
        '@spree/admin-sdk': 'workspace:^',
      },
    })
    writePackageJson(source)

    expect(moveToReleaseLine(dir, LINE)).toEqual([])
    expect(readPackageJson()).toBe(source)
  })

  // Projects created before @spree/docs carried the Spree version depend on
  // its `latest`, which can be ahead of the server.
  it('moves a package on `latest` and older docs onto the line', () => {
    writePackageJson(
      JSON.stringify({
        dependencies: { '@spree/docs': 'latest', '@spree/dashboard': 'latest' },
      }),
    )
    expect(
      moveToReleaseLine(dir, { ...LINE, packages: [...LINE.packages, '@spree/docs'] }),
    ).toEqual([
      { name: '@spree/docs', from: 'latest', to: '^6.0.0-rc.7' },
      { name: '@spree/dashboard', from: 'latest', to: '^6.0.0-rc.7' },
    ])

    writePackageJson(JSON.stringify({ dependencies: { '@spree/docs': '^0.1.421' } }))
    expect(moveToReleaseLine(dir, { ...LINE, packages: ['@spree/docs'] })).toEqual([
      { name: '@spree/docs', from: '^0.1.421', to: '^6.0.0-rc.7' },
    ])
  })

  it('gives release candidate pins a range once the line is a final version', () => {
    writePackageJson(
      JSON.stringify({
        dependencies: {
          '@spree/dashboard': '6.0.0-rc.7',
          '@spree/dashboard-ui': '6.0.0',
          '@spree/admin-sdk': '6.0.1-rc.1',
        },
      }),
    )

    expect(moveToReleaseLine(dir, { ...LINE, version: '6.0.0' })).toEqual([
      { name: '@spree/dashboard', from: '6.0.0-rc.7', to: '^6.0.0' },
    ])
  })

  it('keeps release candidate pins exact while the line is still a release candidate', () => {
    const source = JSON.stringify({ dependencies: { '@spree/dashboard': '6.0.0-rc.6' } })
    writePackageJson(source)

    expect(moveToReleaseLine(dir, LINE)).toEqual([])
    expect(readPackageJson()).toBe(source)
  })

  it('returns [] without a readable package.json', () => {
    expect(moveToReleaseLine(dir, LINE)).toEqual([])
    writePackageJson('{ not json')
    expect(moveToReleaseLine(dir, LINE)).toEqual([])
  })
})

describe('moveToBaseImage', () => {
  let dir: string
  const dockerfile = () => fs.readFileSync(path.join(dir, 'server', 'Dockerfile'), 'utf-8')
  const backup = () => path.join(dir, 'server', 'Dockerfile.bak')
  const infos = () =>
    vi
      .mocked(p.log.info)
      .mock.calls.map(([message]) => message)
      .join('\n')

  beforeEach(() => {
    dir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-upgrade-base-image-'))
    fs.mkdirSync(path.join(dir, 'server'))
    fs.writeFileSync(path.join(dir, 'server', 'Gemfile'), "gem 'spree'\n")
    fs.writeFileSync(path.join(dir, 'server', 'Dockerfile'), 'FROM ruby\nRUN echo mine\n')
    vi.mocked(p.log.warn).mockClear()
    vi.mocked(p.log.info).mockClear()
    vi.mocked(p.confirm).mockReset()
    vi.mocked(execa).mockReset()
    committed()
  })

  // What `git show HEAD:./<file>` answers: the file as it is on disk, so git
  // holds it, unless `changed` names it.
  function committed(changed: string[] = []): void {
    vi.mocked(execa).mockImplementation((async (
      _cmd: string,
      args: string[],
      options: { cwd: string },
    ) => {
      const file = args[1].replace('HEAD:./', '')
      const onDisk = fs.readFileSync(path.join(options.cwd, file))
      return { stdout: changed.includes(file) ? Buffer.from('an older version\n') : onDisk }
    }) as never)
  }

  afterEach(() => {
    vi.mocked(execa).mockReset()
    fs.rmSync(dir, { recursive: true, force: true })
  })

  it('does nothing before the first Spree release with a base image', async () => {
    await moveToBaseImage(dir, { yes: true }, { ...LINE, version: '6.0.4' })

    expect(p.log.info).not.toHaveBeenCalled()
    expect(dockerfile()).toContain('mine')
  })

  it('leaves a project already on the base image alone', async () => {
    fs.writeFileSync(path.join(dir, 'server', 'Dockerfile'), 'RUN spree-image-build gems\n')

    await moveToBaseImage(dir, { yes: true }, { ...LINE, version: '6.1.0' })

    expect(p.log.info).not.toHaveBeenCalled()
    expect(dockerfile()).toBe('RUN spree-image-build gems\n')
  })

  // The move is part of the upgrade, so a script or a coding agent makes it.
  it('replaces the Dockerfile under --yes without asking', async () => {
    await moveToBaseImage(dir, { yes: true }, { ...LINE, version: '6.1.0' })

    expect(p.confirm).not.toHaveBeenCalled()
    expect(dockerfile()).toContain('ghcr.io/spree/spree-base:6')
    expect(dockerfile()).not.toContain('mine')
  })

  it('says the replaced files are in git and how to keep them', async () => {
    await moveToBaseImage(dir, { yes: true }, { ...LINE, version: '6.1.0' })

    expect(execa).toHaveBeenCalledWith(
      'git',
      ['show', 'HEAD:./server/Dockerfile'],
      expect.objectContaining({ cwd: dir }),
    )
    expect(fs.existsSync(backup())).toBe(false)
    expect(infos()).toContain('git diff')
    expect(infos()).toContain('--no-base-image')
  })

  // Compared with the committed content itself: `git status` says nothing
  // about a file marked assume-unchanged or skip-worktree.
  it('saves the replaced files as .bak when they differ from what git holds', async () => {
    committed(['server/Dockerfile'])

    await moveToBaseImage(dir, { yes: true }, { ...LINE, version: '6.1.0' })

    expect(fs.readFileSync(backup(), 'utf-8')).toContain('mine')
    expect(dockerfile()).toContain('ghcr.io/spree/spree-base:6')
    expect(infos()).toContain('.bak')
  })

  // The stock Dockerfile copies `Gemfile*`, so a Gemfile.bak would reach the image.
  it('keeps no copy of the Gemfile, which only has its Ruby pin loosened', async () => {
    vi.mocked(execa).mockRejectedValue(new Error('fatal: not a git repository'))
    fs.writeFileSync(
      path.join(dir, 'server', 'Gemfile'),
      "ruby file: '.ruby-version'\ngem 'spree'\n",
    )
    fs.writeFileSync(path.join(dir, 'server', '.ruby-version'), '4.0.10\n')

    await moveToBaseImage(dir, { yes: true }, { ...LINE, version: '6.1.0' })

    expect(fs.readFileSync(path.join(dir, 'server', 'Gemfile'), 'utf-8')).toContain(
      "ruby '~> 4.0.0'",
    )
    expect(fs.existsSync(path.join(dir, 'server', 'Gemfile.bak'))).toBe(false)
    expect(fs.existsSync(backup())).toBe(true)
  })

  it('saves the replaced files as .bak outside a git repository', async () => {
    vi.mocked(execa).mockRejectedValue(new Error('fatal: not a git repository'))

    await moveToBaseImage(dir, { yes: true }, { ...LINE, version: '6.1.0' })

    expect(fs.readFileSync(backup(), 'utf-8')).toContain('mine')
  })

  it('saves the replaced files as .bak when git does not track them', async () => {
    vi.mocked(execa).mockRejectedValue(
      new Error("fatal: path 'server/Dockerfile' exists on disk, but not in 'HEAD'"),
    )

    await moveToBaseImage(dir, { yes: true }, { ...LINE, version: '6.1.0' })

    expect(fs.readFileSync(backup(), 'utf-8')).toContain('mine')
  })

  // A Dockerfile moved alone would read as a finished move to the next upgrade.
  it('puts every file back when one of them cannot be written', async () => {
    const compose = path.join(dir, 'docker-compose.dev.yml')
    const own = [
      'services:',
      '  web:',
      '    build: ./server',
      '  postgres:',
      '    image: postgres:18-alpine',
      '    environment:',
      '      PGDATA: /var/lib/postgresql/18/docker',
      '    volumes:',
      '      - postgres_data:/var/lib/postgresql',
      '',
    ].join('\n')
    fs.writeFileSync(compose, own)
    fs.chmodSync(compose, 0o444)

    await expect(
      moveToBaseImage(dir, { yes: true }, { ...LINE, version: '6.1.0' }),
    ).rejects.toThrow()

    expect(dockerfile()).toContain('mine')
    expect(fs.readFileSync(compose, 'utf-8')).toBe(own)
  })

  it('never overwrites a backup that is already there', async () => {
    vi.mocked(execa).mockRejectedValue(new Error('fatal: not a git repository'))
    fs.writeFileSync(backup(), 'an earlier backup\n')

    await moveToBaseImage(dir, { yes: true }, { ...LINE, version: '6.1.0' })

    expect(fs.readFileSync(backup(), 'utf-8')).toBe('an earlier backup\n')
    expect(fs.readFileSync(`${backup()}.1`, 'utf-8')).toContain('mine')
    expect(infos()).toContain(path.join('server', 'Dockerfile.bak.1'))
  })

  // The line built into the CLI stands in for a server version nobody read.
  it('does nothing when the server version could not be read', async () => {
    const version = LINE.version
    LINE.version = '6.1.0'
    try {
      await moveToBaseImage(dir, { yes: true }, LINE)
    } finally {
      LINE.version = version
    }

    expect(dockerfile()).toContain('mine')
  })

  it('keeps the Dockerfile with --no-base-image, also under --yes', async () => {
    await moveToBaseImage(dir, { yes: true, baseImage: false }, { ...LINE, version: '6.1.0' })

    expect(p.confirm).not.toHaveBeenCalled()
    expect(dockerfile()).toContain('mine')
  })

  it('asks at a terminal, with yes as the default', async () => {
    vi.mocked(p.confirm).mockResolvedValueOnce(true)

    await moveToBaseImage(dir, {}, { ...LINE, version: '6.1.0' })

    expect(p.confirm).toHaveBeenCalledWith(
      expect.objectContaining({
        initialValue: true,
        message: expect.stringContaining(path.join('server', 'Dockerfile')),
      }),
    )
    expect(dockerfile()).toContain('ghcr.io/spree/spree-base:6')
  })

  it('keeps the Dockerfile when the developer answers no', async () => {
    vi.mocked(p.confirm).mockResolvedValueOnce(false)

    await moveToBaseImage(dir, {}, { ...LINE, version: '6.1.0' })

    expect(dockerfile()).toContain('mine')
    expect(fs.existsSync(backup())).toBe(false)
  })
})

describe('isExactVersion', () => {
  it('tells single versions from ranges and tags', () => {
    expect(isExactVersion('1.0.0')).toBe(true)
    expect(isExactVersion('6.0.0-rc.7')).toBe(true)
    expect(isExactVersion('^6.0.0-rc.7')).toBe(false)
    expect(isExactVersion('~3.1.0')).toBe(false)
    expect(isExactVersion('>=0.5.0 <2.0.0')).toBe(false)
    expect(isExactVersion('1.x')).toBe(false)
    expect(isExactVersion('latest')).toBe(false)
  })
})

describe('isOlderVersion', () => {
  it('orders exact versions by semver precedence', () => {
    expect(isOlderVersion('6.0.0-rc.6', '6.0.0-rc.7')).toBe(true)
    expect(isOlderVersion('6.0.0-rc.9', '6.0.0-rc.10')).toBe(true)
    expect(isOlderVersion('1.0.0-rc.5', '6.0.0-rc.7')).toBe(true)
    expect(isOlderVersion('6.0.0-rc.7', '6.0.0')).toBe(true)
    expect(isOlderVersion('6.0.0-beta.1', '6.0.0-rc.1')).toBe(true)
    expect(isOlderVersion('6.0.0-rc', '6.0.0-rc.1')).toBe(true)
    expect(isOlderVersion('6.0.0-rc.1', '6.0.0-rc.rc')).toBe(true)

    expect(isOlderVersion('6.0.0-rc.7', '6.0.0-rc.7')).toBe(false)
    expect(isOlderVersion('6.0.0', '6.0.0-rc.7')).toBe(false)
    expect(isOlderVersion('6.0.1', '6.0.0')).toBe(false)
    expect(isOlderVersion('6.0.0-rc.10', '6.0.0-rc.9')).toBe(false)
    expect(isOlderVersion('7.0.0-rc.1', '6.9.9')).toBe(false)
  })
})

describe('packageAddArgs', () => {
  it('saves exact versions in the group they are declared in', () => {
    expect(packageAddArgs('pnpm', ['@spree/dashboard@6.0.0'], false)).toEqual([
      'add',
      '--save-exact',
      '@spree/dashboard@6.0.0',
    ])
    expect(packageAddArgs('pnpm', ['@spree/dashboard@6.0.0'], true)).toEqual([
      'add',
      '--save-exact',
      '--save-dev',
      '@spree/dashboard@6.0.0',
    ])
    expect(packageAddArgs('npm', ['@spree/dashboard@6.0.0'], false)).toEqual([
      'install',
      '--save-exact',
      '@spree/dashboard@6.0.0',
    ])
    expect(packageAddArgs('npm', ['@spree/dashboard@6.0.0'], true)).toEqual([
      'install',
      '--save-exact',
      '--save-dev',
      '@spree/dashboard@6.0.0',
    ])
    expect(packageAddArgs('yarn', ['@spree/dashboard@6.0.0'], false)).toEqual([
      'add',
      '--exact',
      '@spree/dashboard@6.0.0',
    ])
    expect(packageAddArgs('yarn', ['@spree/dashboard@6.0.0'], true)).toEqual([
      'add',
      '--exact',
      '--dev',
      '@spree/dashboard@6.0.0',
    ])
  })
})

describe('packageDedupeArgs', () => {
  let projectDir: string
  beforeEach(() => {
    projectDir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-cli-dedupe-test-'))
  })
  afterEach(() => fs.rmSync(projectDir, { recursive: true, force: true }))

  it('dedupes on pnpm, npm and Yarn Berry, and skips Yarn Classic', () => {
    expect(packageDedupeArgs('pnpm', projectDir, projectDir)).toEqual(['dedupe'])
    expect(packageDedupeArgs('npm', projectDir, projectDir)).toEqual(['dedupe'])
    expect(packageDedupeArgs('yarn', projectDir, projectDir)).toBeNull()
    fs.writeFileSync(path.join(projectDir, '.yarnrc.yml'), 'nodeLinker: node-modules\n')
    expect(packageDedupeArgs('yarn', projectDir, projectDir)).toEqual(['dedupe'])
  })

  it('recognises Yarn Berry from the packageManager field', () => {
    fs.writeFileSync(
      path.join(projectDir, 'package.json'),
      JSON.stringify({ packageManager: 'yarn@4.5.1' }),
    )
    expect(packageDedupeArgs('yarn', projectDir, projectDir)).toEqual(['dedupe'])
    expect(packageUpdateArgs('yarn', ['@spree/dashboard'], projectDir, projectDir)).toEqual([
      'up',
      '-R',
      '@spree/dashboard',
    ])

    fs.writeFileSync(
      path.join(projectDir, 'package.json'),
      JSON.stringify({ packageManager: 'yarn@1.22.22' }),
    )
    expect(packageDedupeArgs('yarn', projectDir, projectDir)).toBeNull()
  })
})

describe('packageUpdateArgs', () => {
  it('uses update for pnpm and npm', () => {
    expect(packageUpdateArgs('pnpm', ['@spree/cli'], '/proj', '/proj')).toEqual([
      'update',
      '@spree/cli',
    ])
    expect(packageUpdateArgs('npm', ['@spree/cli'], '/proj', '/proj')).toEqual([
      'update',
      '@spree/cli',
    ])
  })

  it('keeps declared ranges on Yarn Classic and Yarn Berry', () => {
    const projectDir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-cli-yarn-test-'))
    const appDir = path.join(projectDir, 'apps', 'dashboard')
    fs.mkdirSync(appDir, { recursive: true })
    try {
      expect(packageUpdateArgs('yarn', ['@spree/dashboard'], projectDir, appDir)).toEqual([
        'upgrade',
        '@spree/dashboard',
      ])
      fs.writeFileSync(path.join(projectDir, '.yarnrc.yml'), 'nodeLinker: node-modules\n')
      expect(packageUpdateArgs('yarn', ['@spree/dashboard'], projectDir, appDir)).toEqual([
        'up',
        '-R',
        '@spree/dashboard',
      ])
    } finally {
      fs.rmSync(projectDir, { recursive: true, force: true })
    }
  })
})

describe('spree upgrade', () => {
  const mockExeca = vi.mocked(execa)
  let commands: string[]
  let versionProbes: string[]

  // Every docker and package-manager call goes through execa; record them in
  // order, leaving out the read-only probes (`compose ps`, `bundle list`, …).
  // `spreeVersion` is what the server's bundle reports for spree_core.
  function routeExeca({
    failOn,
    failWith,
    skillsStdout = '[]',
    skillsTags = [],
    spreeVersion = '6.0.0.rc7',
  }: {
    failOn?: string
    failWith?: { message?: string; stdout?: string }
    skillsStdout?: string
    skillsTags?: string[]
    spreeVersion?: string | null
  } = {}): void {
    mockExeca.mockImplementation((async (cmd: string, args: string[]) => {
      if (args.includes('ls-remote')) {
        return { stdout: skillsTags.map((tag) => `abc123\trefs/tags/${tag}`).join('\n') }
      }
      // `git show HEAD:./<file>`: the file as it is on disk, so git holds it.
      if (cmd === 'git' && args[0] === 'show') {
        return { stdout: fs.readFileSync(path.join(projectDir, args[1].replace('HEAD:./', ''))) }
      }
      if (args.includes('ps')) return { stdout: 'running' }
      if (args.includes('--name-only')) return { stdout: 'spree\nspree_core\n' }
      if (args.includes('list')) {
        versionProbes.push(`${cmd} ${args.join(' ')}`)
        if (spreeVersion === null) throw new Error('bundler failed')
        return { stdout: `  * spree (${spreeVersion})\n  * spree_core (${spreeVersion})\n` }
      }
      if (args.includes('config')) return { stdout: 'web\n' }
      const command = `${cmd} ${args.join(' ')}`
      commands.push(command)
      if (failOn && command.includes(failOn)) {
        throw Object.assign(new Error(failWith?.message ?? `${failOn} failed`), {
          stdout: failWith?.stdout,
        })
      }
      return { stdout: args.includes('skills') ? skillsStdout : '' }
    }) as never)
  }

  function writeProject({
    ejected,
    dashboardDependencies = { '@spree/dashboard': '^1.0.0' },
  }: {
    ejected: boolean
    dashboardDependencies?: Record<string, string>
  }): void {
    projectDir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-cli-upgrade-run-test-'))
    fs.writeFileSync(
      path.join(projectDir, 'docker-compose.yml'),
      ejected
        ? 'services:\n  web:\n    build: ./server\n'
        : 'services:\n  web:\n    image: spree\n',
    )
    fs.writeFileSync(
      path.join(projectDir, 'package.json'),
      JSON.stringify({ devDependencies: { '@spree/cli': '^3.2.0' } }),
    )
    const dashboardDir = path.join(projectDir, 'apps', 'dashboard')
    fs.mkdirSync(dashboardDir, { recursive: true })
    fs.writeFileSync(
      path.join(dashboardDir, 'package.json'),
      JSON.stringify({ dependencies: dashboardDependencies }),
    )
  }

  async function runUpgrade(argv: string[] = []): Promise<void> {
    const program = new Command()
    registerUpgradeCommand(program)
    await program.parseAsync(['upgrade', '--yes', ...argv], { from: 'user' })
  }

  const originalIsTTY = process.stdin.isTTY

  beforeEach(() => {
    commands = []
    versionProbes = []
    vi.mocked(prompts.log.warn).mockClear()
    vi.mocked(prompts.log.info).mockClear()
    vi.mocked(waitForHealthy).mockClear()
    // A run without --yes asks its questions, which needs a terminal.
    Object.defineProperty(process.stdin, 'isTTY', { value: true, configurable: true })
    routeExeca()
  })

  afterEach(() => {
    mockExeca.mockReset()
    Object.defineProperty(process.stdin, 'isTTY', { value: originalIsTTY, configurable: true })
    fs.rmSync(projectDir, { recursive: true, force: true })
  })

  describe('with no terminal to ask in', () => {
    beforeEach(() => {
      Object.defineProperty(process.stdin, 'isTTY', { value: false, configurable: true })
      vi.mocked(p.cancel).mockClear()
      vi.spyOn(process, 'exit').mockImplementation((code?: number | string | null) => {
        throw new Error(`process.exit(${code})`)
      })
    })

    afterEach(() => vi.mocked(process.exit).mockRestore())

    it('stops before any step without --yes, naming the command that agrees', async () => {
      writeProject({ ejected: true })
      const program = new Command()
      registerUpgradeCommand(program)

      await expect(program.parseAsync(['upgrade'], { from: 'user' })).rejects.toThrow(
        'process.exit(1)',
      )

      expect(commands).toEqual([])
      const message = vi.mocked(p.cancel).mock.calls[0][0]
      expect(message).toContain('spree upgrade --yes')
      expect(message).toContain('--no-base-image')
    })

    it('names a command that keeps the flags the run was given', async () => {
      writeProject({ ejected: true })
      const program = new Command()
      registerUpgradeCommand(program)

      await expect(
        program.parseAsync(['upgrade', '--to', '6.1', '--no-base-image'], { from: 'user' }),
      ).rejects.toThrow('process.exit(1)')

      const message = vi.mocked(p.cancel).mock.calls[0][0]
      expect(message).toContain('spree upgrade --yes --to 6.1 --no-base-image')
      expect(message).not.toContain('add --no-base-image')
    })

    it('still lists the upgrade steps with --plan', async () => {
      writeProject({ ejected: true })
      const program = new Command()
      registerUpgradeCommand(program)

      await program.parseAsync(['upgrade', '--plan'], { from: 'user' })

      expect(p.cancel).not.toHaveBeenCalled()
    })

    function writeOwnDockerfile(): string {
      const dockerfile = path.join(projectDir, 'server', 'Dockerfile')
      fs.mkdirSync(path.join(projectDir, 'server'))
      fs.writeFileSync(path.join(projectDir, 'server', 'Gemfile'), "gem 'spree'\n")
      fs.writeFileSync(dockerfile, 'FROM ruby\nRUN echo mine\n')
      // An ejected project of any starter since 5.4.3.1.
      fs.writeFileSync(
        path.join(projectDir, 'docker-compose.yml'),
        [
          'services:',
          '  web:',
          '    build: ./server',
          '  postgres:',
          '    image: postgres:18-alpine',
          '    environment:',
          '      PGDATA: /var/lib/postgresql/18/docker',
          '    volumes:',
          '      - postgres_data:/var/lib/postgresql',
          '',
        ].join('\n'),
      )
      return dockerfile
    }

    const composeFile = () => fs.readFileSync(path.join(projectDir, 'docker-compose.yml'), 'utf-8')

    it('moves the Docker build onto the base image with --yes once the server is on 6.1', async () => {
      writeProject({ ejected: true })
      routeExeca({ spreeVersion: '6.1.0' })
      const dockerfile = writeOwnDockerfile()

      await runUpgrade()

      expect(fs.readFileSync(dockerfile, 'utf-8')).toContain('ghcr.io/spree/spree-base:6')
      expect(composeFile()).toContain('image: ghcr.io/spree/spree-base:6-build')
    })

    // A restart keeps the container built from the project's old Dockerfile.
    it('starts the running app on the base image at the end, without touching the database', async () => {
      writeProject({ ejected: true })
      routeExeca({ spreeVersion: '6.1.0' })
      writeOwnDockerfile()

      await runUpgrade()

      expect(commands.at(-1)).toBe('docker compose up -d --no-deps --force-recreate web')
      expect(commands).not.toContain('docker compose restart web')
      expect(waitForHealthy).toHaveBeenCalled()
    })

    it('says so when the app does not answer on the base image, and still finishes', async () => {
      writeProject({ ejected: true })
      routeExeca({ spreeVersion: '6.1.0' })
      writeOwnDockerfile()
      vi.mocked(waitForHealthy).mockRejectedValueOnce(new Error('not healthy'))

      await runUpgrade()

      expect(vi.mocked(prompts.log.warn).mock.calls.at(-1)?.[0]).toContain('spree logs')
    })

    it('says so when Docker cannot start the app on the base image, and still finishes', async () => {
      writeProject({ ejected: true })
      routeExeca({ spreeVersion: '6.1.0', failOn: 'up -d' })
      writeOwnDockerfile()

      await runUpgrade()

      expect(vi.mocked(prompts.log.warn).mock.calls.at(-1)?.[0]).toContain('Docker could not start')
      expect(waitForHealthy).not.toHaveBeenCalled()
    })

    // The next run finds the Docker files moved, and only restarts the old container.
    it('says the app still runs the old image when a later step fails', async () => {
      writeProject({ ejected: true })
      routeExeca({ spreeVersion: '6.1.0', failOn: 'spree:upgrade' })
      writeOwnDockerfile()

      await expect(runUpgrade()).rejects.toThrow(/spree:upgrade failed/)

      expect(vi.mocked(prompts.log.warn).mock.calls.at(-1)?.[0]).toContain(
        'still use the old image',
      )
      expect(commands).not.toContain('docker compose up -d --no-deps --force-recreate web')
    })

    it('restarts as before when the Docker files are kept', async () => {
      writeProject({ ejected: true })
      routeExeca({ spreeVersion: '6.1.0' })
      writeOwnDockerfile()

      await runUpgrade(['--no-base-image'])

      expect(commands).toContain('docker compose restart web')
      expect(commands).not.toContain('docker compose up -d --no-deps --force-recreate web')
    })

    // Starters before 5.4.3.1: the stock file would start an empty database.
    it('keeps the Docker files and says why when the database volume is mounted elsewhere', async () => {
      writeProject({ ejected: true })
      routeExeca({ spreeVersion: '6.1.0' })
      const dockerfile = writeOwnDockerfile()
      fs.writeFileSync(
        path.join(projectDir, 'docker-compose.yml'),
        composeFile().replace(
          'postgres_data:/var/lib/postgresql',
          'postgres_data:/var/lib/postgresql/data',
        ),
      )

      await runUpgrade()

      expect(fs.readFileSync(dockerfile, 'utf-8')).toContain('mine')
      const warning = vi
        .mocked(prompts.log.warn)
        .mock.calls.map(([message]) => message)
        .join('\n')
      expect(warning).toContain('docker-compose.yml keeps the development database differently')
      expect(commands).toContain('docker compose restart web')
    })

    it('does not warn about the database under --no-base-image', async () => {
      writeProject({ ejected: true })
      routeExeca({ spreeVersion: '6.1.0' })
      writeOwnDockerfile()
      fs.writeFileSync(
        path.join(projectDir, 'docker-compose.yml'),
        composeFile().replace(
          'postgres_data:/var/lib/postgresql',
          'postgres_data:/var/lib/postgresql/data',
        ),
      )

      await runUpgrade(['--no-base-image'])

      expect(prompts.log.warn).not.toHaveBeenCalled()
      expect(vi.mocked(prompts.log.info).mock.calls.map(([message]) => message)).toContainEqual(
        expect.stringContaining('Leaving the Docker build as it is'),
      )
    })

    it('keeps the Docker files with --yes --no-base-image', async () => {
      writeProject({ ejected: true })
      routeExeca({ spreeVersion: '6.1.0' })
      const dockerfile = writeOwnDockerfile()

      await runUpgrade(['--no-base-image'])

      expect(fs.readFileSync(dockerfile, 'utf-8')).toContain('mine')
    })

    it('keeps the Docker files while the server is on 6.0', async () => {
      writeProject({ ejected: true })
      routeExeca({ spreeVersion: '6.0.7' })
      const dockerfile = writeOwnDockerfile()

      await runUpgrade()

      expect(fs.readFileSync(dockerfile, 'utf-8')).toContain('mine')
    })
  })

  it('bumps the packages after the gems and before migrations and backfills on an ejected project', async () => {
    writeProject({ ejected: true })

    await runUpgrade()

    expect(commands).toEqual([
      'docker compose exec web bundle update spree spree_core',
      'pnpm update @spree/cli',
      'pnpm dedupe',
      'pnpm update @spree/dashboard',
      'pnpm dedupe',
      'docker compose exec web bin/rails spree:install:migrations db:migrate',
      'docker compose exec web bin/rails spree:upgrade',
      'docker compose restart web',
    ])
  })

  it('bumps the packages after the image pull and before the migrating recreate on an image-based project', async () => {
    writeProject({ ejected: false })

    await runUpgrade()

    expect(commands).toEqual([
      'docker compose pull',
      'pnpm update @spree/cli',
      'pnpm dedupe',
      'pnpm update @spree/dashboard',
      'pnpm dedupe',
      'docker compose up -d --no-deps web',
      'docker compose up -d --wait',
      'docker compose exec web bin/rails spree:upgrade',
    ])
  })

  it("moves the old line's ranges to the Spree version before updating", async () => {
    writeProject({ ejected: true })

    await runUpgrade()

    const dashboard = JSON.parse(
      fs.readFileSync(path.join(projectDir, 'apps', 'dashboard', 'package.json'), 'utf-8'),
    )
    expect(dashboard.dependencies['@spree/dashboard']).toBe('^6.0.0-rc.7')
  })

  it('installs pinned packages at the Spree version and keeps them pinned', async () => {
    writeProject({
      ejected: true,
      dashboardDependencies: {
        '@spree/dashboard': '6.0.0-rc.6',
        '@spree/dashboard-ui': '6.0.0-rc.6',
        '@spree/dashboard-core': '6.0.0-rc.7',
        '@spree/admin-sdk': '^6.0.0-rc.6',
      },
    })

    await runUpgrade()

    expect(commands).toEqual([
      'docker compose exec web bundle update spree spree_core',
      'pnpm update @spree/cli',
      'pnpm dedupe',
      'pnpm update @spree/admin-sdk',
      'pnpm add --save-exact @spree/dashboard@6.0.0-rc.7 @spree/dashboard-ui@6.0.0-rc.7',
      'pnpm dedupe',
      'docker compose exec web bin/rails spree:install:migrations db:migrate',
      'docker compose exec web bin/rails spree:upgrade',
      'docker compose restart web',
    ])
  })

  it('leaves pins newer than the Spree version it was built with', async () => {
    writeProject({
      ejected: true,
      dashboardDependencies: { '@spree/dashboard': '6.0.0', '@spree/dashboard-ui': '6.0.1' },
    })

    await runUpgrade()

    expect(commands.filter((command) => command.startsWith('pnpm'))).toEqual([
      'pnpm update @spree/cli',
      'pnpm dedupe',
      'pnpm dedupe',
    ])
  })

  it('moves the packages to the Spree version the server runs, not the one built in', async () => {
    writeProject({
      ejected: true,
      dashboardDependencies: {
        '@spree/dashboard': '6.0.0-rc.7',
        '@spree/dashboard-core': '^1.0.0',
      },
    })
    routeExeca({ spreeVersion: '6.0.0.rc8' })

    await runUpgrade()

    expect(commands.filter((command) => command.startsWith('pnpm'))).toEqual([
      'pnpm update @spree/cli',
      'pnpm dedupe',
      'pnpm update @spree/dashboard-core',
      'pnpm add --save-exact @spree/dashboard@6.0.0-rc.8',
      'pnpm dedupe',
    ])
    const dashboard = JSON.parse(
      fs.readFileSync(path.join(projectDir, 'apps', 'dashboard', 'package.json'), 'utf-8'),
    )
    expect(dashboard.dependencies['@spree/dashboard-core']).toBe('^6.0.0-rc.8')
  })

  it('gives release candidate pins a range back when the final release lands', async () => {
    writeProject({
      ejected: true,
      dashboardDependencies: {
        '@spree/dashboard': '6.0.0-rc.7',
        '@spree/dashboard-ui': '6.0.0-rc.7',
        '@spree/dashboard-core': '6.0.0-rc.7',
      },
    })
    const dashboardPackageJson = path.join(projectDir, 'apps', 'dashboard', 'package.json')
    const manifest = JSON.parse(fs.readFileSync(dashboardPackageJson, 'utf-8'))
    manifest.devDependencies = { '@spree/admin-sdk': '6.0.0-rc.7' }
    fs.writeFileSync(dashboardPackageJson, JSON.stringify(manifest))
    routeExeca({ spreeVersion: '6.0.0' })

    await runUpgrade()

    expect(commands.filter((command) => command.startsWith('pnpm'))).toEqual([
      'pnpm update @spree/cli',
      'pnpm dedupe',
      'pnpm update @spree/dashboard @spree/dashboard-ui @spree/dashboard-core @spree/admin-sdk',
      'pnpm dedupe',
    ])
    const dashboard = JSON.parse(fs.readFileSync(dashboardPackageJson, 'utf-8'))
    expect(dashboard.dependencies).toEqual({
      '@spree/dashboard': '^6.0.0',
      '@spree/dashboard-ui': '^6.0.0',
      '@spree/dashboard-core': '^6.0.0',
    })
    expect(dashboard.devDependencies).toEqual({ '@spree/admin-sdk': '^6.0.0' })
  })

  it('keeps a pin on a final version exact', async () => {
    writeProject({ ejected: true, dashboardDependencies: { '@spree/dashboard': '6.0.0' } })
    routeExeca({ spreeVersion: '6.0.1' })

    await runUpgrade()

    expect(commands).toContain('pnpm add --save-exact @spree/dashboard@6.0.1')
  })

  it('reads a pulled image from a one-off container, since the running one is still the old image', async () => {
    writeProject({ ejected: false })

    await runUpgrade()

    expect(versionProbes).toEqual(['docker compose run --rm --no-deps -T web bundle list'])
  })

  it('falls back to the built-in Spree version, with a warning, when the server cannot say', async () => {
    writeProject({ ejected: true, dashboardDependencies: { '@spree/dashboard': '6.0.0-rc.6' } })
    routeExeca({ spreeVersion: null })

    await runUpgrade()

    expect(commands).toContain('pnpm add --save-exact @spree/dashboard@6.0.0-rc.7')
    expect(vi.mocked(prompts.log.warn)).toHaveBeenCalledWith(
      expect.stringContaining("Could not read the server's Spree version"),
    )
  })

  it('moves nothing on a server from before the packages shared its version', async () => {
    writeProject({ ejected: true, dashboardDependencies: { '@spree/dashboard': '1.0.0-rc.6' } })
    routeExeca({ spreeVersion: '5.6.2' })

    await runUpgrade()

    expect(commands.filter((command) => command.startsWith('pnpm'))).toEqual([
      'pnpm update @spree/cli',
      'pnpm dedupe',
      'pnpm dedupe',
    ])
  })

  it('has already bumped the packages when a backfill fails', async () => {
    writeProject({ ejected: true })
    routeExeca({ failOn: 'spree:upgrade' })

    await expect(runUpgrade()).rejects.toThrow(/spree:upgrade failed/)

    expect(commands).toContain('pnpm update @spree/dashboard')
    expect(commands.at(-1)).toBe('docker compose exec web bin/rails spree:upgrade')
  })

  describe('when `compose ps` fails', () => {
    function failProbe(stderr: string): void {
      mockExeca.mockImplementation((async (_cmd: string, args: string[]) => {
        if (args.includes('ps')) {
          throw Object.assign(
            new Error(
              "Command failed with exit code 1: docker compose ps web --format '{{.State}}'",
            ),
            { exitCode: 1, stderr },
          )
        }
        return { stdout: '' }
      }) as never)
    }

    beforeEach(() => {
      writeProject({ ejected: false })
      vi.spyOn(process, 'exit').mockImplementation(((code: number) => {
        throw Object.assign(new Error('exit'), { code })
      }) as never)
    })

    afterEach(() => {
      vi.restoreAllMocks()
    })

    it('says Docker is not running when the daemon is down', async () => {
      failProbe(
        'failed to connect to the docker API at unix:///var/run/docker.sock; check if the path is correct and if the daemon is running',
      )

      await expect(runUpgrade()).rejects.toMatchObject({ code: 1 })

      expect(vi.mocked(p.cancel)).toHaveBeenCalledWith(
        expect.stringMatching(/^Docker is not running\./),
      )
      expect(commands).toEqual([])
    })

    it('says Docker is not installed when the docker command is missing', async () => {
      mockExeca.mockImplementation((async () => {
        throw Object.assign(new Error('Command failed with ENOENT: docker compose ps web'), {
          code: 'ENOENT',
          originalMessage: 'spawn docker ENOENT',
          stderr: '',
        })
      }) as never)

      await expect(runUpgrade()).rejects.toMatchObject({ code: 1 })

      expect(vi.mocked(p.cancel)).toHaveBeenCalledWith(
        expect.stringMatching(/^Docker is not installed/),
      )
    })

    it("shows Docker's own reason for any other failure", async () => {
      failProbe('no such service: web')

      await expect(runUpgrade()).rejects.toMatchObject({ code: 1 })

      const message = vi.mocked(p.cancel).mock.calls.at(-1)?.[0]
      expect(message).toMatch(/no such service: web/)
      expect(message).not.toMatch(/Command failed/)
    })
  })

  describe('agent skills', () => {
    const update = 'pnpm dlx skills add spree/agent-skills --skill * --yes --json'

    function writeSkillsLock(skills: Record<string, string>): void {
      fs.writeFileSync(
        path.join(projectDir, 'skills-lock.json'),
        JSON.stringify({
          version: 2,
          skills: Object.fromEntries(
            Object.entries(skills).map(([name, source]) => [
              name,
              { source, sourceType: 'github', skillPath: `skills/${name}/SKILL.md` },
            ]),
          ),
        }),
      )
    }

    function installSpreeSkills(): void {
      writeSkillsLock({
        'spree-api-v3': 'spree/agent-skills',
        'release-notes': 'acme/skills',
        'spree-checkout': 'https://github.com/spree/agent-skills.git',
      })
    }

    async function runInteractively(confirm: (message: string) => boolean): Promise<void> {
      vi.mocked(p.confirm).mockClear()
      vi.mocked(p.confirm).mockImplementation((async ({ message }: { message: string }) =>
        confirm(message)) as never)
      const program = new Command()
      registerUpgradeCommand(program)
      await program.parseAsync(['upgrade'], { from: 'user' })
    }

    afterEach(() => {
      packageManager.name = 'pnpm'
    })

    it('installs every Spree skill from the main branch, after the packages and before migrations', async () => {
      writeProject({ ejected: true })
      installSpreeSkills()

      await runUpgrade()

      expect(commands).toContain(update)
      expect(commands.indexOf(update)).toBeGreaterThan(
        commands.indexOf('pnpm update @spree/dashboard'),
      )
      expect(commands.indexOf(update)).toBeLessThan(
        commands.indexOf('docker compose exec web bin/rails spree:install:migrations db:migrate'),
      )
    })

    it("installs the skills release for the server's Spree version", async () => {
      writeProject({ ejected: true })
      installSpreeSkills()
      routeExeca({
        spreeVersion: '6.0.4',
        skillsTags: ['v0.3.0', 'v6.0.0', 'v6.0.1', 'v6.0.5', 'v6.1.0'],
      })

      await runInteractively(() => true)

      expect(commands).toContain(
        'pnpm dlx skills add spree/agent-skills#v6.0.1 --skill * --yes --json',
      )
      expect(vi.mocked(p.confirm)).toHaveBeenCalledWith(
        expect.objectContaining({
          message: 'Update the Spree agent skills to v6.0.1, the release for Spree 6.0.4?',
        }),
      )
    })

    it('removes the Spree skills the new release no longer has, and no one else’s', async () => {
      writeProject({ ejected: true })
      installSpreeSkills()
      routeExeca({
        spreeVersion: '6.0.4',
        skillsTags: ['v6.0.1'],
        skillsStdout: JSON.stringify([{ name: 'spree-api-v3', status: 'installed' }]),
      })

      await runUpgrade()

      const add = commands.indexOf(
        'pnpm dlx skills add spree/agent-skills#v6.0.1 --skill * --yes --json',
      )
      const remove = commands.indexOf('pnpm dlx skills remove spree-checkout --yes')
      expect(add).toBeGreaterThan(-1)
      expect(remove).toBeGreaterThan(add)
      expect(commands.filter((command) => command.includes('skills remove'))).toHaveLength(1)
    })

    it('removes nothing when the skills CLI reports no skills', async () => {
      writeProject({ ejected: true })
      installSpreeSkills()
      routeExeca({ spreeVersion: '6.0.4', skillsTags: ['v6.0.1'] })

      await runUpgrade()

      expect(commands.some((command) => command.includes('skills remove'))).toBe(false)
    })

    it('keeps the Spree skills the lockfile already records at the new release', async () => {
      writeProject({ ejected: true })
      fs.writeFileSync(
        path.join(projectDir, 'skills-lock.json'),
        JSON.stringify({
          version: 2,
          skills: {
            'spree-api-v3': { source: 'spree/agent-skills', ref: 'v6.0.1', sourceType: 'github' },
          },
        }),
      )
      routeExeca({
        spreeVersion: '6.0.4',
        skillsTags: ['v6.0.1'],
        skillsStdout: JSON.stringify([{ name: 'spree-checkout', status: 'installed' }]),
      })

      await runUpgrade()

      expect(commands.some((command) => command.includes('skills remove'))).toBe(false)
    })

    it('names the obsolete skills it could not remove', async () => {
      writeProject({ ejected: true })
      installSpreeSkills()
      routeExeca({
        spreeVersion: '6.0.4',
        skillsTags: ['v6.0.1'],
        skillsStdout: JSON.stringify([{ name: 'spree-api-v3', status: 'installed' }]),
        failOn: 'skills remove',
      })

      await runUpgrade()

      expect(
        vi
          .mocked(prompts.log.warn)
          .mock.calls.some(([message]) =>
            String(message).includes('pnpm dlx skills remove spree-checkout --yes'),
          ),
      ).toBe(true)
    })

    it('runs the skills CLI with npx in npm and Yarn projects', async () => {
      writeProject({ ejected: true })
      installSpreeSkills()
      packageManager.name = 'yarn'

      await runUpgrade()

      expect(commands).toContain('npx --yes skills add spree/agent-skills --skill * --yes --json')
    })

    it('asks before updating the skills, and skips them when declined', async () => {
      writeProject({ ejected: false })
      installSpreeSkills()

      await runInteractively((message) => !message.includes('agent skills'))

      expect(vi.mocked(p.confirm)).toHaveBeenCalledWith(
        expect.objectContaining({ message: expect.stringContaining('agent skills') }),
      )
      expect(commands.some((command) => command.includes('skills'))).toBe(false)
      expect(commands).toContain('docker compose exec web bin/rails spree:upgrade')
    })

    it.each([
      ['has no skills lockfile', () => {}],
      [
        'has only skills from other sources',
        () => writeSkillsLock({ 'release-notes': 'acme/skills' }),
      ],
      [
        'has an unreadable skills lockfile',
        () => fs.writeFileSync(path.join(projectDir, 'skills-lock.json'), '{ not json'),
      ],
    ])('neither asks nor updates when the project %s', async (_case, setup) => {
      writeProject({ ejected: true })
      fs.mkdirSync(path.join(projectDir, '.agents', 'skills', 'release-notes'), {
        recursive: true,
      })
      setup()

      await runInteractively(() => true)

      expect(vi.mocked(p.confirm)).not.toHaveBeenCalledWith(
        expect.objectContaining({ message: expect.stringContaining('agent skills') }),
      )
      expect(commands.some((command) => command.includes('skills'))).toBe(false)
    })

    function lastWarning(): string | undefined {
      return vi.mocked(prompts.log.warn).mock.calls.at(-1)?.[0]
    }

    it("warns with the skills CLI's reason and carries on when the update fails", async () => {
      writeProject({ ejected: true })
      installSpreeSkills()
      routeExeca({
        failOn: 'skills add',
        failWith: {
          message: 'Command failed with exit code 1: pnpm dlx skills add',
          stdout: JSON.stringify([
            { status: 'failed', error: 'Failed to clone repository\nAuthentication failed' },
          ]),
        },
      })

      await runUpgrade()

      const warning = lastWarning()
      expect(warning).toContain('The Spree agent skills were not updated')
      expect(warning).toContain('pnpm dlx skills add spree/agent-skills --skill "*" --yes')
      expect(warning).not.toContain('--json')
      expect(warning).toContain('Failed to clone repository\nAuthentication failed')
      expect(warning).not.toContain('Command failed')
      expect(commands.at(-1)).toBe('docker compose restart web')
    })

    it('warns when a skill failed to install although the run exited with code 0', async () => {
      writeProject({ ejected: true })
      installSpreeSkills()
      routeExeca({
        skillsStdout: JSON.stringify([
          { name: 'spree-api-v3', status: 'installed' },
          { name: 'spree-checkout', status: 'failed', error: 'EACCES: permission denied' },
        ]),
      })

      await runUpgrade()

      const warning = lastWarning()
      expect(warning).toContain('The Spree agent skills were not updated')
      expect(warning).toContain('spree-checkout: EACCES: permission denied')
      expect(warning).not.toContain('spree-api-v3')
    })

    it('shows only the last lines of a failure without colour codes', async () => {
      writeProject({ ejected: true })
      installSpreeSkills()
      routeExeca({
        failOn: 'skills add',
        failWith: {
          message: [
            ...Array.from({ length: 20 }, (_, index) => `progress line ${index}`),
            '\u001b[31mCommand timed out after 120000 milliseconds\u001b[39m',
          ].join('\n'),
        },
      })

      await runUpgrade()

      const warning = lastWarning()
      expect(warning).toContain('Command timed out after 120000 milliseconds')
      expect(warning).not.toContain('\u001b[31m')
      expect(warning).not.toContain('progress line 10')
      expect(warning).toContain('progress line 19')
    })
  })

  it('skips only the upgrade tasks when the operator declines them', async () => {
    writeProject({ ejected: true })
    vi.mocked(p.confirm).mockImplementation(
      (async ({ message }: { message: string }) => !message.includes('upgrade tasks')) as never,
    )

    const program = new Command()
    registerUpgradeCommand(program)
    await program.parseAsync(['upgrade'], { from: 'user' })

    expect(commands).toContain(
      'docker compose exec web bin/rails spree:install:migrations db:migrate',
    )
    expect(commands).not.toContain('docker compose exec web bin/rails spree:upgrade')
  })

  it('runs only the rake task with --plan or --step', async () => {
    writeProject({ ejected: true })

    await runUpgrade(['--plan'])
    await runUpgrade(['--step', 'channels'])

    expect(commands).toEqual([
      'docker compose exec -e DRY_RUN=1 web bin/rails spree:upgrade',
      'docker compose exec -e STEP=channels web bin/rails spree:upgrade',
    ])
  })
})
