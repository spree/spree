import {
  createHash,
  generateKeyPairSync,
  type KeyObject,
  randomUUID,
  sign as signBytes,
} from 'node:crypto'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { FetchResult } from '../src/store/guarded-fetch'
import { guardedFetch } from '../src/store/guarded-fetch'
import { defaultStoreTools } from '../src/store/tools/define'
import { AGENT_IP, handlerFor, STORE_RECORD, stubApi } from './support'

vi.mock('../src/store/guarded-fetch', () => ({ guardedFetch: vi.fn() }))
const fetched = vi.mocked(guardedFetch)

const PROFILE = 'https://agent.example/.well-known/ucp'
const STORE = { ...STORE_RECORD, storefront_url: 'https://shop.example.test' }
const CART = {
  id: 'cart_1',
  token: 'secret',
  currency: 'USD',
  items: [],
  total: '0.00',
  item_total: '0.00',
}

interface Pair {
  privateKey: KeyObject
  jwk: Record<string, unknown>
}
const P256 = pair('p256', 'P-256')

function pair(kid: string, curve: 'P-256' | 'P-384' | 'Ed25519' | 'P-521'): Pair {
  const { publicKey, privateKey } =
    curve === 'Ed25519'
      ? generateKeyPairSync('ed25519')
      : generateKeyPairSync('ec', { namedCurve: curve })
  return { privateKey, jwk: { ...publicKey.export({ format: 'jwk' }), kid, use: 'sig' } }
}

interface Signing {
  key?: Pair
  /** The components covered, in place of all the request carries. */
  components?: string[]
  /** What the signer took the address to be. */
  authority?: string
  path?: string
  params?: string
  headers?: Record<string, string>
  meta?: unknown
  /** The body sent, when it is not the one signed. */
  sentBody?: (body: string) => string
}

const LINES = { line_items: [{ item: { id: 'variant_1' }, quantity: 1 }] }

/** A signed tool call, built from the specification's text and not from the package's own code. */
function signed(tool = 'create_cart', args: object = { cart: LINES }, signing: Signing = {}) {
  const { key = P256, authority = 'shop.example.test', path = '/mcp' } = signing
  const meta = 'meta' in signing ? signing.meta : { 'ucp-agent': { profile: PROFILE } }
  const body = JSON.stringify({
    jsonrpc: '2.0',
    id: 42,
    method: 'tools/call',
    params: { name: tool, arguments: { ...args, ...(meta ? { meta } : {}) } },
  })
  const headers: Record<string, string> = {
    'content-type': 'application/json',
    'ucp-agent': `profile="${PROFILE}"`,
    'idempotency-key': randomUUID(),
    'content-digest': `sha-256=:${createHash('sha256').update(body).digest('base64')}:`,
    ...signing.headers,
  }
  const derived: Record<string, string> = {
    '"@method"': 'POST',
    '"@authority"': authority,
    '"@path"': path,
  }
  const components = signing.components ?? [
    ...Object.keys(derived),
    ...['content-digest', 'content-type', 'ucp-agent', 'idempotency-key'].map(
      (name) => `"${name}"`,
    ),
  ]
  const params = `(${components.join(' ')});keyid="${key.jwk.kid}"${signing.params ?? ''}`
  const base = [
    ...components.map((component) => {
      const value =
        derived[component] ??
        (component.includes(';key=')
          ? headers['signature-agent'].slice('sig1='.length)
          : headers[component.replaceAll('"', '')])
      return `${component}: ${value}`
    }),
    `"@signature-params": ${params}`,
  ].join('\n')
  const hash = { 'P-256': 'sha256', 'P-384': 'sha384', 'P-521': 'sha512' }[key.jwk.crv as string]
  const signature = signBytes(hash ?? null, Buffer.from(base), {
    key: key.privateKey,
    dsaEncoding: 'ieee-p1363',
  })
  // The address the host received the request on, which a proxy made an internal one.
  return new Request('http://10.0.0.5:3000/mcp?route=internal', {
    method: 'POST',
    headers: {
      ...headers,
      accept: 'application/json, text/event-stream',
      'signature-input': `sig1=${params}`,
      signature: `sig1=:${signature.toString('base64')}:`,
    },
    body: signing.sentBody ? signing.sentBody(body) : body,
  })
}

function without(request: Request, ...names: string[]) {
  for (const name of names) request.headers.delete(name)
  return request
}

const profileWith = (...keys: unknown[]): FetchResult => ({
  ok: true,
  status: 200,
  body: JSON.stringify({ ucp: { version: '2026-08-25' }, keys }),
})

function setup(store: object = STORE) {
  const { client, calls } = stubApi({
    'GET /store': store,
    'POST /carts': CART,
    'GET /carts/cart_1': CART,
    'GET /products': { data: [], meta: {} },
  })
  const handler = handlerFor(client)
  const created = () => calls.find((call) => call.method === 'POST')?.headers
  return { handler, calls, created }
}

async function refusalOf(request: Request, store?: object) {
  const { handler, created } = setup(store)
  const response = await handler(request)
  const body = await response.json()
  expect(created()).toBeUndefined()
  expect(body).toMatchObject({ jsonrpc: '2.0', id: 42 })
  return [response.status, body.error?.code, body.error?.data.code]
}

beforeEach(() => {
  fetched.mockReset().mockResolvedValue(profileWith(P256.jwk))
})
afterEach(() => {
  vi.useRealTimers()
})

describe('a signed call that creates a cart', () => {
  it('is reported as verified, checked against the storefront address and not the one it arrived on', async () => {
    const { handler, created } = setup()
    const response = await handler(signed())

    expect(response.status).toBe(200)
    expect(created()?.get('x-spree-agent-verified')).toBe('true')
    expect(created()?.get('x-spree-agent-profile-url')).toBe(PROFILE)
    expect(fetched).toHaveBeenCalledWith(PROFILE, expect.anything())
  })

  it.each([
    ['P-384', pair('p384', 'P-384')],
    ['Ed25519', pair('ed', 'Ed25519')],
  ])('verifies a %s key', async (_curve, key) => {
    fetched.mockResolvedValue(profileWith(P256.jwk, key.jwk))
    const { handler, created } = setup()
    await handler(signed('create_checkout', { checkout: LINES }, { key }))

    expect(created()?.get('x-spree-agent-verified')).toBe('true')
  })

  it('uses the key it can check when another kind of key has the same id', async () => {
    fetched.mockResolvedValue(profileWith(pair('p256', 'P-521').jwk, P256.jwk))
    const { handler, created } = setup()
    await handler(signed())

    expect(created()?.get('x-spree-agent-verified')).toBe('true')
  })

  it('tries each kind of key listed under one id', async () => {
    const key = pair('p256', 'Ed25519')
    fetched.mockResolvedValue(profileWith(P256.jwk, key.jwk))
    const { handler, created } = setup()
    await handler(signed('create_cart', { cart: LINES }, { key }))

    expect(created()?.get('x-spree-agent-verified')).toBe('true')
  })

  it('passes over a malformed key listed under the same id', async () => {
    const malformed = { kid: 'p256', kty: { toString: 1, valueOf: 1 }, crv: 'P-256' }
    fetched.mockResolvedValue(profileWith(P256.jwk, malformed))
    const { handler, created } = setup()
    await handler(signed())

    expect(created()?.get('x-spree-agent-verified')).toBe('true')
  })

  it('verifies the shape shared with Web Bot Auth', async () => {
    const key = pair('unset', 'Ed25519')
    const { crv, kty, x } = key.jwk
    key.jwk.kid = createHash('sha256').update(JSON.stringify({ crv, kty, x })).digest('base64url')
    fetched.mockResolvedValue(profileWith(key.jwk))
    const now = Math.floor(Date.now() / 1000)
    const webBotAuth = {
      key,
      headers: { 'signature-agent': `sig1="${PROFILE}";type=jwks_uri` },
      components: [
        ...['"@method"', '"@authority"', '"@path"', '"signature-agent";key="sig1"', '"ucp-agent"'],
        ...['"idempotency-key"', '"content-digest"', '"content-type"'],
      ],
      params: `;created=${now};expires=${now + 60};tag="web-bot-auth"`,
    }
    const { handler, created } = setup()
    await handler(signed('create_cart', { cart: LINES }, webBotAuth))
    expect(created()?.get('x-spree-agent-verified')).toBe('true')

    // The tag asks for the key's own thumbprint as its id.
    key.jwk.kid = 'any-name'
    fetched.mockResolvedValue(profileWith(key.jwk))
    expect(await refusalOf(signed('create_cart', { cart: LINES }, webBotAuth))).toEqual([
      401,
      -32_000,
      'signature_invalid',
    ])
  })

  it('takes the profile from the header alone', async () => {
    const { handler, created } = setup()
    await handler(signed('create_cart', { cart: LINES }, { meta: undefined }))

    expect(created()?.get('x-spree-agent-verified')).toBe('true')
    expect(created()?.get('x-spree-agent-profile-url')).toBe(PROFILE)
  })

  it('takes the profile from meta alone', async () => {
    const request = signed(
      'create_cart',
      { cart: LINES },
      {
        components: ['"@method"', '"@authority"', '"@path"', '"content-digest"', '"content-type"'],
      },
    )
    const { handler, created } = setup()
    await handler(without(request, 'ucp-agent', 'idempotency-key'))

    expect(created()?.get('x-spree-agent-verified')).toBe('true')
  })

  it('passes when one of several signatures verifies', async () => {
    const good = signed()
    good.headers.set(
      'signature-input',
      `other=("@authority");keyid="x", ${good.headers.get('signature-input')}`,
    )
    good.headers.set('signature', `other=:AAAA:, ${good.headers.get('signature')}`)
    const { handler, created } = setup()
    await handler(good)

    expect(created()?.get('x-spree-agent-verified')).toBe('true')
  })

  it('reads the profile again for a key added since it was kept', async () => {
    vi.useFakeTimers({ toFake: ['Date'], now: Date.now() })
    const added = pair('added', 'P-256')
    const { handler, calls } = setup()
    await handler(signed())
    vi.setSystemTime(Date.now() + 1_000)
    fetched.mockResolvedValue(profileWith(P256.jwk, added.jwk))
    await handler(signed('create_cart', { cart: LINES }, { key: added }))

    const created = calls.filter((call) => call.method === 'POST')
    expect(created.map((call) => call.headers.get('x-spree-agent-verified'))).toEqual([
      'true',
      'true',
    ])
    expect(fetched).toHaveBeenCalledTimes(2)
  })
})

describe('a bad signature', () => {
  const INVALID = [401, -32_000, 'signature_invalid']
  const cart = (signing: Signing) => signed('create_cart', { cart: LINES }, signing)

  it('is refused for another key under the same id', async () => {
    expect(await refusalOf(cart({ key: pair('p256', 'P-256') }))).toEqual(INVALID)
  })

  it.each<[string, Signing]>([
    ['another store', { authority: 'other.example.test' }],
    ['the address the host received it on', { authority: '10.0.0.5:3000' }],
    ['another path', { path: '/other' }],
    ['a tag of another purpose', { params: ';tag="other"' }],
    ['an expiry that has passed', { params: ';expires=1700000000' }],
    ['a time in the future', { params: ';created=4000000000' }],
    ['another algorithm than its key has', { params: ';alg="ed25519"' }],
    [
      'only the address, leaving the body open',
      { components: ['"@method"', '"@authority"', '"@path"'] },
    ],
    [
      'the headers without its idempotency key',
      {
        components: [
          ...['"@method"', '"@authority"', '"@path"', '"content-digest"', '"content-type"'],
          '"ucp-agent"',
        ],
      },
    ],
    [
      'one component twice',
      {
        components: [
          ...['"@method"', '"@method"', '"@authority"', '"@path"', '"content-digest"'],
          ...['"content-type"', '"ucp-agent"', '"idempotency-key"'],
        ],
      },
    ],
  ])('is refused when it is for %s', async (_name, signing) => {
    expect(await refusalOf(cart(signing))).toEqual(INVALID)
  })

  it('is refused for a body changed on the way, before the profile is fetched', async () => {
    const request = cart({ sentBody: (body) => body.replace('variant_1', 'variant_2') })

    expect(await refusalOf(request)).toEqual([400, -32_600, 'digest_mismatch'])
    expect(fetched).not.toHaveBeenCalled()
  })

  it('is refused when one of its two headers is missing', async () => {
    const missing = [401, -32_000, 'signature_missing']

    expect(await refusalOf(without(signed(), 'signature'))).toEqual(missing)
    expect(await refusalOf(without(signed(), 'signature-input'))).toEqual(missing)
  })

  it.each(['sig1', 'sig1=("@method"', 'sig1="text"', '', 'sig1=();keyid=1'])(
    'is refused when Signature-Input is %j',
    async (value) => {
      const request = signed()
      request.headers.set('signature-input', value)
      expect(await refusalOf(request)).toEqual(INVALID)
    },
  )

  it.each<[string, unknown]>([
    ['lists no such key', { ...P256.jwk, kid: 'other' }],
    ['lists the key for encryption', { ...P256.jwk, use: 'enc' }],
    ['lists the key for another operation', { ...P256.jwk, key_ops: ['sign'] }],
    ['lists something that is not a key', 'p256'],
  ])('is refused when the profile %s', async (_name, key) => {
    fetched.mockResolvedValue(profileWith(key))
    expect(await refusalOf(signed())).toEqual([401, -32_000, 'key_not_found'])
  })

  it('is refused when the profile has no keys', async () => {
    fetched.mockResolvedValue({ ok: true, status: 200, body: '{"ucp":{}}' })
    expect(await refusalOf(signed())).toEqual([401, -32_000, 'key_not_found'])
  })

  it('is refused for a key of a kind the store cannot check', async () => {
    const key = pair('p521', 'P-521')
    fetched.mockResolvedValue(profileWith(key.jwk))
    expect(await refusalOf(cart({ key }))).toEqual([400, -32_600, 'algorithm_unsupported'])
  })

  it('is refused for a key whose members are not text', async () => {
    fetched.mockResolvedValue({
      ok: true,
      status: 200,
      body: `{"keys":[{"kid":"p256","kty":"EC","crv":"P-256","y":"AAAA","x":${'['.repeat(10_000)}${']'.repeat(10_000)}}]}`,
    })
    const params = ';tag="web-bot-auth"'
    expect(await refusalOf(cart({ params }))).toEqual([400, -32_600, 'algorithm_unsupported'])
  })

  it('is refused for a key that is not on its curve', async () => {
    fetched.mockResolvedValue(profileWith({ ...P256.jwk, x: 'AAAA' }))
    expect(await refusalOf(signed())).toEqual(INVALID)
  })

  it('is refused when the header and meta name different profiles', async () => {
    const meta = { 'ucp-agent': { profile: 'https://famous.example/ucp' } }
    expect(await refusalOf(cart({ meta }))).toEqual(INVALID)
    expect(fetched).not.toHaveBeenCalled()
  })

  it('is refused when the profile is not an https address', async () => {
    const http = { 'ucp-agent': 'profile="http://agent.example/ucp"' }
    expect(await refusalOf(cart({ headers: http, meta: undefined }))).toEqual([
      400,
      -32_001,
      'invalid_profile_url',
    ])
  })

  it('is refused by a store with no storefront address to check it against', async () => {
    expect(await refusalOf(signed(), { ...STORE, storefront_url: null })).toEqual(INVALID)
  })
})

describe('a call that proves nothing', () => {
  it('is served without a signature, and never fetches the profile', async () => {
    const { handler, created } = setup()
    const response = await handler(without(signed(), 'signature', 'signature-input'))

    expect(response.status).toBe(200)
    expect(created()?.get('x-spree-agent-verified')).toBe('false')
    expect(created()?.get('x-spree-agent-profile-url')).toBe(PROFILE)
    expect(fetched).not.toHaveBeenCalled()
  })

  it('is served when the profile cannot be fetched, with its checkout link', async () => {
    fetched.mockResolvedValue({ ok: false, error: 'timeout' })
    const { client, calls } = stubApi({ 'GET /store': STORE, 'POST /carts': CART })
    const handler = handlerFor(client, { checkoutPath: ({ id }) => `/resume/${id}` })
    const response = await handler(signed())

    expect(response.status).toBe(200)
    const { result } = await response.json()
    expect(result.structuredContent.continue_url).toBe('https://shop.example.test/resume/cart_1')
    const created = calls.find((call) => call.method === 'POST')
    expect(created?.headers.get('x-spree-agent-verified')).toBe('false')
  })

  it('is served when it names no profile, such as one signed for a bot check', async () => {
    const { handler, created } = setup()
    const request = signed('create_cart', { cart: LINES }, { meta: undefined })
    const response = await handler(without(request, 'ucp-agent'))

    expect(response.status).toBe(200)
    expect(created()?.get('x-spree-agent-verified')).toBe('false')
  })
})

describe('which calls are checked', () => {
  const forged = { key: pair('p256', 'P-256') }

  it('checks a call about a checkout', async () => {
    const id = 'cart_1.secret'
    for (const [tool, args] of [
      ['get_checkout', { id }],
      ['update_checkout', { id, checkout: LINES }],
      ['cancel_checkout', { id }],
    ] as const) {
      const { handler } = setup()
      expect((await handler(signed(tool, args, forged))).status, tool).toBe(401)
    }
  })

  it('ignores a signature on any other call', async () => {
    for (const [tool, args] of [
      ['search_catalog', { catalog: {} }],
      ['get_cart', { id: 'cart_1.secret' }],
    ] as const) {
      const { handler } = setup()
      expect((await handler(signed(tool, args, forged))).status, tool).toBe(200)
    }
    expect(fetched).not.toHaveBeenCalled()
  })

  it('fetches no profile for a tool the store does not offer', async () => {
    const { client } = stubApi({ 'GET /store': STORE })
    const tools = defaultStoreTools.filter((tool) => tool.name !== 'create_cart')
    const response = await handlerFor(client, { tools })(signed('create_cart', {}, forged))

    expect(response.status).toBe(200)
    expect(fetched).not.toHaveBeenCalled()
  })

  it('counts profile addresses against the address the host reports', async () => {
    const { handler, calls } = setup()
    for (let index = 0; index <= 10; index += 1) {
      const profile = `https://agent.example/${index}`
      const request = signed(
        'create_cart',
        { cart: LINES },
        { headers: { 'ucp-agent': `profile="${profile}"` }, meta: { 'ucp-agent': { profile } } },
      )
      expect((await handler(request)).status).toBe(200)
    }

    const verified = calls
      .filter((call) => call.method === 'POST')
      .map((call) => call.headers.get('x-spree-agent-verified'))
    expect(verified).toEqual([...Array(10).fill('true'), 'false'])
    expect(calls[0].headers.get('x-spree-buyer-ip')).toBe(AGENT_IP)
  })
})
