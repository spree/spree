import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync } from 'node:fs'
import type { RequestListener } from 'node:http'
import { createServer, type Server } from 'node:https'
import type { AddressInfo } from 'node:net'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from 'vitest'
import { guardedFetch, MAX_OPEN_LOOKUPS } from '../src/store/guarded-fetch'
import { isPublicAddress } from '../src/store/public-address'

// The guard refuses every address a test server can listen on, so the tests
// that need an answer count one loopback address as public. Everything else,
// the socket and the TLS handshake included, is real.
const network = vi.hoisted(() => ({
  names: {} as Record<string, string[][]>,
  lookups: 0,
  /** Set to hold every lookup's answer back until it is called. */
  held: undefined as Array<() => void> | undefined,
  treatAsPublic: undefined as string | undefined,
  ca: undefined as string | undefined,
}))

vi.mock('node:dns', () => ({
  lookup: (name: string, _options: unknown, callback: (...args: unknown[]) => void) => {
    network.lookups += 1
    const answers = network.names[name]
    // The last answer stands for every lookup after it.
    const addresses = answers && (answers.length > 1 ? answers.shift() : answers[0])
    const settle = () => {
      if (!addresses) return callback(Object.assign(new Error('not found'), { code: 'ENOTFOUND' }))
      callback(
        null,
        addresses.map((address) => ({ address, family: address.includes(':') ? 6 : 4 })),
      )
    }
    if (network.held) network.held.push(settle)
    else settle()
  },
}))

vi.mock('node:https', async (original) => {
  const https = await original<typeof import('node:https')>()
  return {
    ...https,
    request: (url: URL, options: object, listener: never) =>
      https.request(url, { ...options, ca: network.ca }, listener),
  }
})

vi.mock('../src/store/public-address', async (original) => {
  const real = await original<typeof import('../src/store/public-address')>()
  return {
    isPublicAddress: (address: string) =>
      address === network.treatAsPublic || real.isPublicAddress(address),
  }
})

let certificate: { key: string; cert: string }
let server: Server | undefined
let requests = 0

beforeAll(() => {
  const directory = mkdtempSync(join(tmpdir(), 'spree-mcp-'))
  const [key, cert] = [join(directory, 'key.pem'), join(directory, 'cert.pem')]
  execFileSync(
    'openssl',
    [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '1',
      '-subj',
      '/CN=agent.example',
    ].concat(['-addext', 'subjectAltName=DNS:agent.example', '-keyout', key, '-out', cert]),
    { stdio: 'ignore' },
  )
  certificate = { key: readFileSync(key, 'utf8'), cert: readFileSync(cert, 'utf8') }
  rmSync(directory, { recursive: true })
})

afterEach(() => {
  server?.closeAllConnections()
  server?.close()
  server = undefined
  Object.assign(network, {
    names: {},
    lookups: 0,
    held: undefined,
    treatAsPublic: undefined,
    ca: undefined,
  })
  requests = 0
})

afterAll(() => {
  vi.restoreAllMocks()
})

/** A server for agent.example, and the address that reaches it. */
async function serve(listener: RequestListener, { reachable = true } = {}): Promise<string> {
  server = createServer(certificate, (request, response) => {
    requests += 1
    listener(request, response)
  })
  await new Promise<void>((resolve) => server?.listen(0, '127.0.0.1', resolve))
  network.names['agent.example'] = [['127.0.0.1']]
  network.ca = certificate.cert
  if (reachable) network.treatAsPublic = '127.0.0.1'
  return `https://agent.example:${(server.address() as AddressInfo).port}/profile`
}

const fetchIt = (address: string, options: { maxBytes?: number; timeoutMs?: number } = {}) =>
  guardedFetch(address, { maxBytes: 1_000, timeoutMs: 2_000, ...options })

describe('isPublicAddress', () => {
  it.each([
    '8.8.8.8',
    '1.1.1.1',
    '172.32.0.1',
    '100.128.0.1',
    '2606:4700:4700::1111',
    '2a00:1450::1',
  ])('takes %s', (address) => expect(isPublicAddress(address)).toBe(true))

  it.each([
    '0.0.0.0',
    '10.1.2.3',
    '100.64.0.1',
    '127.0.0.1',
    '169.254.169.254',
    '172.16.0.1',
    '192.0.0.1',
    '192.0.2.1',
    '192.168.1.1',
    '198.18.0.1',
    '224.0.0.1',
    '255.255.255.255',
    '::',
    '::1',
    'fe80::1',
    'fe80::1%en0',
    'fc00::1',
    'fd12:3456::1',
    'fec0::1',
    'ff02::1',
    '2001:db8::1',
    // An IPv4 address inside an IPv6 one: mapped, compatible, translated, Teredo and 6to4.
    '::ffff:127.0.0.1',
    '::ffff:7f00:1',
    '::ffff:8.8.8.8',
    '::127.0.0.1',
    '64:ff9b::7f00:1',
    '64:ff9b:1::7f00:1',
    '2001:0:7f00:1::',
    '2002:7f00:1::',
    'agent.example',
    '',
  ])('refuses %j', (address) => expect(isPublicAddress(address)).toBe(false))
})

describe('guardedFetch', () => {
  it('reads an https address', async () => {
    const address = await serve((_request, response) => response.end('{"keys":[]}'))

    expect(await fetchIt(address)).toEqual({ ok: true, status: 200, body: '{"keys":[]}' })
  })

  it('answers a server error with its status', async () => {
    const address = await serve((_request, response) => response.writeHead(503).end('down'))

    expect(await fetchIt(address)).toEqual({ ok: true, status: 503, body: 'down' })
  })

  it.each([
    'http://agent.example/',
    'ftp://agent.example/',
    'file:///etc/passwd',
    'https://user:secret@agent.example/',
    'agent.example',
    '',
  ])('refuses the address %j', async (address) => {
    expect(await fetchIt(address)).toEqual({ ok: false, error: 'invalid_url' })
  })

  it.each([
    'https://127.0.0.1/',
    'https://2130706433/',
    'https://0x7f.1/',
    'https://0177.0.0.1/',
    'https://169.254.169.254/latest/meta-data/',
    'https://[::1]/',
    'https://[::ffff:127.0.0.1]/',
    'https://[::ffff:a9fe:a9fe]/',
    'https://[64:ff9b::a00:1]/',
  ])('refuses the literal address %s without a lookup', async (address) => {
    expect(await fetchIt(address)).toEqual({ ok: false, error: 'private_address' })
    expect(network.lookups).toBe(0)
  })

  it.each([['127.0.0.1'], ['10.0.0.5'], ['::1'], ['::ffff:127.0.0.1'], ['fd00::1']])(
    'refuses a name that resolves to %s',
    async (address) => {
      network.names['internal.example'] = [[address]]

      expect(await fetchIt('https://internal.example/')).toEqual({
        ok: false,
        error: 'private_address',
      })
    },
  )

  it('checks the address it connects to, not an earlier answer for the name', async () => {
    const address = await serve((_request, response) => response.end('{}'), { reachable: false })
    network.names['agent.example'] = [['8.8.8.8'], ['127.0.0.1']]
    // What a check before connecting would see.
    const { lookup } = await import('node:dns')
    await new Promise<void>((resolve) => lookup('agent.example', {}, () => resolve()))

    expect(await fetchIt(address)).toEqual({ ok: false, error: 'private_address' })
    expect(requests).toBe(0)
  })

  it('looks a name up once for each connection, and uses no earlier connection', async () => {
    const address = await serve((_request, response) => response.end('{}'))
    network.names['agent.example'] = [['127.0.0.1'], ['10.0.0.5']]

    expect(await fetchIt(address)).toMatchObject({ ok: true })
    expect(network.lookups).toBe(1)
    expect(await fetchIt(address)).toEqual({ ok: false, error: 'private_address' })
    expect(requests).toBe(1)
  })

  it('connects only to the public addresses of a name that has both kinds', async () => {
    const address = await serve((_request, response) => response.end('{}'))
    network.names['agent.example'] = [['10.0.0.5', '::1', '127.0.0.1']]

    expect(await fetchIt(address)).toMatchObject({ ok: true })
  })

  it('refuses a redirect without following it', async () => {
    const address = await serve((_request, response) =>
      response.writeHead(302, { location: 'https://agent.example/other' }).end(),
    )

    expect(await fetchIt(address)).toEqual({ ok: false, error: 'redirect' })
    expect(requests).toBe(1)
  })

  it('refuses a body over the limit, stated or not', async () => {
    const stated = await serve((_request, response) => response.end('x'.repeat(1_001)))
    expect(await fetchIt(stated)).toEqual({ ok: false, error: 'too_large' })
    server?.close()

    const endless = await serve((_request, response) => {
      const timer = setInterval(() => response.write('x'.repeat(400)), 1)
      response.on('close', () => clearInterval(timer))
    })
    expect(await fetchIt(endless)).toEqual({ ok: false, error: 'too_large' })
  })

  it('gives up on a server that is slow to answer or to finish', async () => {
    const silent = await serve(() => {})
    expect(await fetchIt(silent, { timeoutMs: 100 })).toEqual({ ok: false, error: 'timeout' })
    server?.closeAllConnections()
    server?.close()

    const slow = await serve((_request, response) => response.write('{'))
    expect(await fetchIt(slow, { timeoutMs: 100 })).toEqual({ ok: false, error: 'timeout' })
  })

  it('answers for a server that switches protocols, which ends the request with no error', async () => {
    const address = await serve((request) => {
      request.socket.write(
        'HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n',
      )
    })

    expect(await fetchIt(address)).toEqual({ ok: false, error: 'connection_failed' })
  })

  it('refuses a certificate it cannot trust', async () => {
    const address = await serve((_request, response) => response.end('{}'))
    network.ca = undefined

    expect(await fetchIt(address)).toEqual({ ok: false, error: 'connection_failed' })
    expect(requests).toBe(0)
  })

  it('answers for a name that does not resolve', async () => {
    expect(await fetchIt('https://nowhere.example/')).toEqual({
      ok: false,
      error: 'unresolved_host',
    })
  })
})

describe('names that are slow to resolve', () => {
  it('count until they resolve, not until their fetch times out', async () => {
    const held: Array<() => void> = []
    network.held = held
    const slow = await Promise.all(
      Array.from({ length: MAX_OPEN_LOOKUPS }, (_, index) =>
        fetchIt(`https://slow-${index}.example/`, { timeoutMs: 50 }),
      ),
    )
    expect(slow.every((result) => !result.ok && result.error === 'timeout')).toBe(true)

    expect(await fetchIt('https://one-more.example/')).toEqual({
      ok: false,
      error: 'unresolved_host',
    })
    expect(network.lookups).toBe(MAX_OPEN_LOOKUPS)

    network.held = undefined
    for (const settle of held) settle()
    const address = await serve((_request, response) => response.end('{}'))
    expect(await fetchIt(address)).toEqual({ ok: true, status: 200, body: '{}' })
  })
})
