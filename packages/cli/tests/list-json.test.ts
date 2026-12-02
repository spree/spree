import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { Command } from 'commander'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { registerApiKeyCommand } from '../src/commands/api-key'
import { registerAuthCommand } from '../src/commands/auth'
import { captureTask } from '../src/docker'

vi.mock('../src/context', () => ({
  detectProject: () => ({ mode: 'docker', projectDir: '/proj', port: 3000 }),
}))
vi.mock('../src/docker', () => ({ captureTask: vi.fn() }))
vi.mock('@clack/prompts', () => ({
  spinner: vi.fn(() => ({ start: vi.fn(), stop: vi.fn() })),
  log: { info: vi.fn() },
}))

let output: string

beforeEach(() => {
  output = ''
  vi.spyOn(console, 'log').mockImplementation((line = '') => {
    output += `${line}\n`
  })
})

afterEach(() => vi.restoreAllMocks())

async function run(register: (program: Command) => void, argv: string[]): Promise<void> {
  const program = new Command().exitOverride()
  register(program)
  await program.parseAsync(argv, { from: 'user' })
}

describe('spree api-key list --json', () => {
  it('prints the keys the server listed, with only a prefix of a secret key', async () => {
    vi.mocked(captureTask).mockResolvedValue(
      'key_abc|Storefront|publishable|pk_1234567890abcdef|2026-01-02 10:00|active\nkey_def|Agent|secret|sk_9f8e7d6c5b4a|2026-01-01 09:00|revoked\n',
    )

    await run(registerApiKeyCommand, ['api-key', 'list', '--json'])

    expect(JSON.parse(output)).toEqual([
      {
        id: 'key_abc',
        name: 'Storefront',
        type: 'publishable',
        token: 'pk_1234567890abcdef',
        token_prefix: 'pk_123456789',
        created_at: '2026-01-02 10:00',
        status: 'active',
      },
      {
        id: 'key_def',
        name: 'Agent',
        type: 'secret',
        token: null,
        token_prefix: 'sk_9f8e7d6c5',
        created_at: '2026-01-01 09:00',
        status: 'revoked',
      },
    ])
  })

  it('keeps a name that holds a `|`, from old and new servers alike', async () => {
    vi.mocked(captureTask).mockResolvedValue(
      'key_abc|Ops|EU|publishable|pk_1234567890abcdef|2026-01-02 10:00|active\n',
    )

    await run(registerApiKeyCommand, ['api-key', 'list', '--json'])

    expect(JSON.parse(output)).toEqual([
      expect.objectContaining({
        id: 'key_abc',
        name: 'Ops|EU',
        type: 'publishable',
        token: 'pk_1234567890abcdef',
        status: 'active',
      }),
    ])
  })

  it('never prints more of a secret key than its prefix', async () => {
    // A server that printed a whole secret key must not get it onto the screen.
    vi.mocked(captureTask).mockResolvedValue(
      'key_def|Agent|secret|sk_9f8e7d6c5b4a3210fedcba|2026-01-01 09:00|active\n',
    )

    await run(registerApiKeyCommand, ['api-key', 'list', '--json'])
    await run(registerApiKeyCommand, ['api-key', 'list'])

    expect(output).toContain('sk_9f8e7d6c5')
    expect(output).not.toContain('b4a3210fedcba')
  })

  it('prints an empty list when there are no keys', async () => {
    vi.mocked(captureTask).mockResolvedValue('')

    await run(registerApiKeyCommand, ['api-key', 'list', '--json'])

    expect(JSON.parse(output)).toEqual([])
  })
})

describe('spree auth list --json', () => {
  const savedHome = process.env.XDG_CONFIG_HOME
  let home: string

  beforeEach(() => {
    home = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-auth-list-'))
    process.env.XDG_CONFIG_HOME = home
  })

  afterEach(() => {
    if (savedHome === undefined) delete process.env.XDG_CONFIG_HOME
    else process.env.XDG_CONFIG_HOME = savedHome
    fs.rmSync(home, { recursive: true, force: true })
  })

  it('prints each profile without its full key', async () => {
    fs.mkdirSync(path.join(home, 'spree'))
    fs.writeFileSync(
      path.join(home, 'spree', 'config.json'),
      JSON.stringify({
        defaultProfile: 'prod',
        profiles: { prod: { baseUrl: 'https://store.example.com', token: 'sk_1234567890abcdef' } },
      }),
    )

    await run(registerAuthCommand, ['auth', 'list', '--json'])

    expect(JSON.parse(output)).toEqual([
      {
        name: 'prod',
        base_url: 'https://store.example.com',
        key_prefix: 'sk_123456789',
        default: true,
      },
    ])
    expect(output).not.toContain('abcdef')
  })
})
