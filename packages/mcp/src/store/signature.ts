import { createHash, createPublicKey, timingSafeEqual, verify } from 'node:crypto'
import type { BareItem, Dictionary, InnerList, Parameters } from 'structured-headers'
import { isInnerList, parseDictionary, serializeInnerList, serializeItem } from 'structured-headers'
import type { Json } from '../json'
import { isObject } from '../json'

// HTTP Message Signatures (RFC 9421) as the Universal Commerce Protocol uses
// them. See https://ucp.dev/2026-08-25/specification/signatures/

/** A code from the specification's signature errors. */
export type SignatureErrorCode =
  | 'signature_missing'
  | 'signature_invalid'
  | 'key_not_found'
  | 'digest_mismatch'
  | 'algorithm_unsupported'

export interface SignatureError {
  code: SignatureErrorCode
  content: string
}

export interface SignedRequest {
  method: string
  /** The address the signer called, which the caller of this module decides, never the request. */
  address: URL
  headers: Headers
  /** The body as it arrived: its digest is over the raw bytes. */
  body: Uint8Array
}

/** A signature that covers all it must, ready to check against the signer's keys. */
export interface Candidate {
  keyid: string
  algorithm?: BareItem
  tag?: BareItem
  base: Buffer
  signature: Uint8Array
}

/** Clocks differ a little, so a time this close to now still counts. */
const CLOCK_SKEW_S = 60

interface Algorithm {
  /** The curve's name in OpenSSL's hash and key choice. Null for Ed25519, which hashes by itself. */
  hash: string | null
  /** Its name in a key's `alg`, and in a signature's `alg` parameter. */
  jwa: string
  registered: string
  members: readonly ('crv' | 'kty' | 'x' | 'y')[]
}

/** Every verifier must take P-256. The other two are what UCP names besides. */
const ALGORITHMS: Record<string, Algorithm> = {
  'EC/P-256': {
    hash: 'sha256',
    jwa: 'ES256',
    registered: 'ecdsa-p256-sha256',
    members: ['crv', 'kty', 'x', 'y'],
  },
  'EC/P-384': {
    hash: 'sha384',
    jwa: 'ES384',
    registered: 'ecdsa-p384-sha384',
    members: ['crv', 'kty', 'x', 'y'],
  },
  'OKP/Ed25519': {
    hash: null,
    jwa: 'EdDSA',
    registered: 'ed25519',
    members: ['crv', 'kty', 'x'],
  },
}

/** Whether a request says it is signed: one of the two headers alone already does. */
export function isSigned(headers: Headers): boolean {
  return headers.has('signature') || headers.has('signature-input')
}

/**
 * The request's signatures that cover what UCP requires, or the first reason
 * none does. Reads no key, so a request that cannot pass never causes a fetch.
 */
export function readSignatures(request: SignedRequest): Candidate[] | SignatureError {
  const { headers } = request
  const input = headers.get('signature-input')
  const values = headers.get('signature')
  if (input === null || values === null) {
    const missing = input === null ? 'Signature-Input' : 'Signature'
    return { code: 'signature_missing', content: `The ${missing} header is missing.` }
  }

  let inputs: Dictionary
  let signatures: Dictionary
  try {
    inputs = parseDictionary(input)
    signatures = parseDictionary(values)
  } catch {
    return invalid('The Signature-Input or Signature header cannot be read.')
  }

  const candidates: Candidate[] = []
  let failure: SignatureError | undefined
  for (const [label, member] of inputs) {
    const result = readSignature(request, member, signatures.get(label)?.[0])
    if ('code' in result) failure ??= result
    else candidates.push(result)
  }
  if (candidates.length > 0) return candidates
  return failure ?? invalid('The Signature-Input header names no signature.')
}

/** Null when one of the signatures verifies against one of the keys, or the first reason none does. */
export function checkSignatures(candidates: Candidate[], keys: unknown): SignatureError | null {
  let failure: SignatureError | undefined
  for (const candidate of candidates) {
    const error = checkSignature(candidate, keys)
    if (!error) return null
    failure ??= error
  }
  return failure ?? invalid('The request carries no signature.')
}

function readSignature(
  request: SignedRequest,
  input: Dictionary extends Map<string, infer Member> ? Member : never,
  signature: unknown,
): Candidate | SignatureError {
  if (!isInnerList(input) || !(signature instanceof ArrayBuffer)) {
    return invalid(
      'A signature needs a list of components in Signature-Input and its bytes in Signature.',
    )
  }
  const [components, parameters] = input
  const keyid = parameters.get('keyid')
  if (typeof keyid !== 'string') return invalid('The signature has no keyid.')

  // A tag scopes a signature to another purpose. Web Bot Auth's is the one UCP shares.
  const tag = parameters.get('tag')
  if (tag !== undefined && tag !== 'web-bot-auth') {
    return invalid(`The signature for key kid=${keyid} has a tag this store does not accept.`)
  }
  const untimely = timeProblem(parameters)
  if (untimely) return invalid(`The signature for key kid=${keyid} ${untimely}.`)

  const covered = new Set(components.map(([name, params]) => (params.size === 0 ? name : null)))
  if (components.some(([name]) => name === 'signature-agent')) covered.add('signature-agent')
  const uncovered = requiredComponents(request).filter((name) => !covered.has(name))
  if (uncovered.length > 0) {
    return invalid(`The signature for key kid=${keyid} does not cover ${uncovered.join(', ')}.`)
  }
  if (!digestMatches(request)) {
    return {
      code: 'digest_mismatch',
      content: 'The Content-Digest header is not the sha-256 digest of the body.',
    }
  }

  const base = signatureBase(request, input)
  if (base === null) {
    return invalid(`The signature for key kid=${keyid} covers a component this store cannot read.`)
  }
  return {
    keyid,
    tag,
    algorithm: parameters.get('alg'),
    base,
    signature: new Uint8Array(signature),
  }
}

/**
 * What a signature must cover. A component left out is one anyone could have
 * changed. The query is not here: the store's own address has none.
 */
function requiredComponents({ headers, body }: SignedRequest): string[] {
  return [
    '@method',
    '@authority',
    '@path',
    ...(body.byteLength > 0 ? ['content-digest', 'content-type'] : []),
    ...['ucp-agent', 'signature-agent', 'idempotency-key'].filter((name) => headers.has(name)),
  ]
}

/** Neither time is required. One the signer did state is held to. */
function timeProblem(parameters: Parameters): string | undefined {
  const now = Date.now() / 1000
  const created = parameters.get('created')
  const expires = parameters.get('expires')
  if (created !== undefined && !(typeof created === 'number' && created <= now + CLOCK_SKEW_S))
    return 'was created in the future'
  if (expires !== undefined && !(typeof expires === 'number' && expires >= now - CLOCK_SKEW_S))
    return 'has expired'
  return undefined
}

function digestMatches({ headers, body }: SignedRequest): boolean {
  if (body.byteLength === 0) return true
  try {
    const stated = parseDictionary(headers.get('content-digest') ?? '').get('sha-256')?.[0]
    const actual = createHash('sha256').update(body).digest()
    return (
      stated instanceof ArrayBuffer &&
      stated.byteLength === actual.byteLength &&
      timingSafeEqual(new Uint8Array(stated), actual)
    )
  } catch {
    return false
  }
}

/** The text that was signed (RFC 9421 §2.5), or null when a component has no value here. */
function signatureBase(request: SignedRequest, input: InnerList): Buffer | null {
  const lines = new Map<string, string>()
  for (const [name, params] of input[0]) {
    const value = typeof name === 'string' ? componentValue(request, name, params) : null
    const identifier = serializeItem([name, params])
    // Covering one component twice is an error, not a repeat.
    if (value === null || lines.has(identifier)) return null
    lines.set(identifier, value)
  }
  lines.set('"@signature-params"', serializeInnerList(input))
  // A header's bytes arrive as one character each.
  return Buffer.from([...lines].map(([name, value]) => `${name}: ${value}`).join('\n'), 'latin1')
}

function componentValue(request: SignedRequest, name: string, params: Parameters): string | null {
  const { address, method, headers } = request
  if (name.startsWith('@')) {
    if (params.size > 0) return null
    switch (name) {
      case '@method':
        return method
      case '@authority':
        return address.host
      case '@scheme':
        return address.protocol.slice(0, -1)
      case '@path':
        return address.pathname
      case '@query':
        return address.search || '?'
      case '@target-uri':
        return address.href
      case '@request-target':
        return `${address.pathname}${address.search}`
      default:
        return null
    }
  }

  const value = /^[a-z0-9-]+$/.test(name) ? headers.get(name) : null
  if (value === null || params.size === 0) return value

  // `;key` names one member of a dictionary, as Web Bot Auth covers its
  // Signature-Agent. RFC 9421's other parameters are not used by UCP.
  const key = params.get('key')
  if (params.size > 1 || typeof key !== 'string') return null
  try {
    const member = parseDictionary(value).get(key)
    if (!member) return null
    return isInnerList(member) ? serializeInnerList(member) : serializeItem(member)
  } catch {
    return null
  }
}

function checkSignature(candidate: Candidate, keys: unknown): SignatureError | null {
  const { keyid } = candidate
  const named = Array.isArray(keys)
    ? keys.filter(
        (entry): entry is Json => isObject(entry) && entry.kid === keyid && canVerify(entry),
      )
    : []
  if (named.length === 0) {
    return {
      code: 'key_not_found',
      content: `The agent's profile lists no signing key with kid=${keyid}.`,
    }
  }

  // Keys of different kinds may share an id, as alternatives (RFC 7517 §4.5).
  // One of each kind, so a profile full of keys cannot make this slow. The
  // algorithm is the key's, never one the request chose.
  const usable = new Map<Algorithm, Json>()
  for (const key of named) {
    const algorithm = algorithmOf(key)
    if (algorithm && !usable.has(algorithm)) usable.set(algorithm, key)
  }
  if (usable.size === 0) {
    return {
      code: 'algorithm_unsupported',
      content: `This store cannot verify the algorithm of key kid=${keyid}.`,
    }
  }
  return [...usable].some(([algorithm, key]) => verifies(candidate, algorithm, key))
    ? null
    : invalid(`Signature verification failed for key kid=${keyid}.`)
}

function verifies(candidate: Candidate, algorithm: Algorithm, key: Json): boolean {
  if (candidate.algorithm !== undefined && candidate.algorithm !== algorithm.registered)
    return false

  const jwk = Object.fromEntries(algorithm.members.map((name) => [name, key[name]])) as JsonWebKey
  if (candidate.tag === 'web-bot-auth' && candidate.keyid !== thumbprint(jwk)) return false
  try {
    const publicKey = createPublicKey({ key: jwk, format: 'jwk' })
    return verify(
      algorithm.hash,
      candidate.base,
      { key: publicKey, dsaEncoding: 'ieee-p1363' },
      candidate.signature,
    )
  } catch {
    return false
  }
}

/** The algorithm a key is for, or undefined when this store cannot check it. */
function algorithmOf(key: Json): Algorithm | undefined {
  // The profile is the agent's own text: an object here can throw when made a string.
  if (typeof key.kty !== 'string' || typeof key.crv !== 'string') return undefined
  const kind = `${key.kty}/${key.crv}`
  const algorithm = Object.hasOwn(ALGORITHMS, kind) ? ALGORITHMS[kind] : undefined
  if (!algorithm?.members.every((name) => typeof key[name] === 'string')) return undefined
  return key.alg == null || key.alg === algorithm.jwa ? algorithm : undefined
}

function canVerify(key: Json): boolean {
  if (key.use === 'enc') return false
  return !Array.isArray(key.key_ops) || key.key_ops.includes('verify')
}

/** RFC 7638: the digest of the key's required members, in the alphabetical order `members` has. */
function thumbprint(jwk: JsonWebKey): string {
  return createHash('sha256').update(JSON.stringify(jwk)).digest('base64url')
}

function invalid(content: string): SignatureError {
  return { code: 'signature_invalid', content }
}
