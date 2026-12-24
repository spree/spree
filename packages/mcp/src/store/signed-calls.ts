import { parseDictionary } from 'structured-headers'
import type { Json } from '../json'
import { isObject } from '../json'
import { type AgentProfiles, createAgentProfiles } from './agent-profiles'
import { mcpAddress } from './profile'
import type { SignatureErrorCode } from './signature'
import { checkSignatures, isSigned, readSignatures } from './signature'
import { agentProfile } from './ucp'

/**
 * The calls whose signature is checked: the ones about a checkout, and the
 * ones that create a cart or checkout. Checking one needs the agent's profile,
 * so any other call never fetches it and ignores a signature.
 */
const CHECKED_TOOLS: ReadonlySet<string> = new Set([
  'create_cart',
  'create_checkout',
  'get_checkout',
  'update_checkout',
  'complete_checkout',
  'cancel_checkout',
])

type RefusalCode = SignatureErrorCode | 'invalid_profile_url'

/** The HTTP status and JSON-RPC code the specification gives each error. */
const REFUSALS: Record<RefusalCode, [status: number, code: number]> = {
  signature_missing: [401, -32_000],
  signature_invalid: [401, -32_000],
  key_not_found: [401, -32_000],
  digest_mismatch: [400, -32_600],
  algorithm_unsupported: [400, -32_600],
  invalid_profile_url: [400, -32_001],
}

export interface AgentCall {
  request: Request
  /** The body as it arrived. */
  body: Uint8Array
  /** The JSON-RPC message in the body. */
  message: unknown
  callerAddress: string
  /** The store's storefront URL setting. */
  storefrontUrl: string | null | undefined
}

export interface SignatureCheck {
  /** The answer to a bad signature. */
  refusal?: Response
  /** The profile address whose key signed this call. Undefined for a call that proves nothing. */
  verifiedProfile?: string
}

/**
 * Checks the signature on an agent's call. An unsigned call passes with
 * nothing proven, and so does a signed one whose profile cannot be fetched:
 * the agent can still build a cart and hand over its checkout link.
 */
export function createSignatureCheck(
  /** The tools this server offers: a call to any other is not worth a fetch. */
  offered: readonly string[],
  profiles: AgentProfiles = createAgentProfiles(),
): (call: AgentCall) => Promise<SignatureCheck> {
  const checked: ReadonlySet<unknown> = new Set(offered.filter((name) => CHECKED_TOOLS.has(name)))
  return async ({ request, body, message, callerAddress, storefrontUrl }) => {
    const { headers } = request
    if (!isObject(message) || message.method !== 'tools/call' || !isSigned(headers)) return {}
    const params = isObject(message.params) ? message.params : {}
    if (!checked.has(params.name)) return {}

    const refuse = (code: RefusalCode, content: string) => ({
      refusal: refusal(message.id, code, content),
    })
    const args = isObject(params.arguments) ? params.arguments : {}
    const named = namedProfiles(headers, args.meta)
    // Not a UCP agent: whatever it signed for, such as a bot check in front of
    // the storefront, it is served as any caller that did not sign.
    if (named.length === 0) return {}

    const [profileUrl, other] = named
    if (!profileUrl || (named.length > 1 && !other)) {
      return refuse('invalid_profile_url', "The agent's profile must be an https address.")
    }
    if (other && other !== profileUrl) {
      return refuse('signature_invalid', 'UCP-Agent and meta["ucp-agent"] name different profiles.')
    }
    const address = storefrontUrl ? mcpAddress(storefrontUrl) : ''
    if (!URL.canParse(address)) {
      return refuse(
        'signature_invalid',
        'This store has no storefront address to check a signature against. Send the request unsigned.',
      )
    }

    const candidates = readSignatures({
      method: request.method,
      address: new URL(address),
      headers,
      body,
    })
    if (!Array.isArray(candidates)) return refuse(candidates.code, candidates.content)

    const startedAt = Date.now()
    const profile = await profiles.read(profileUrl, callerAddress)
    if (!profile) return {}

    let error = checkSignatures(candidates, profile.keys)
    if (error?.code === 'key_not_found') {
      // The agent may have added the key since its profile was kept.
      const fresh = await profiles.refresh(profileUrl, callerAddress, startedAt)
      if (fresh) error = checkSignatures(candidates, fresh.keys)
    }
    return error ? refuse(error.code, error.content) : { verifiedProfile: profileUrl }
  }
}

/**
 * The profile address in each of the two places UCP names one: the UCP-Agent
 * header, and `meta`, which MCP requires. Undefined for one that is there and
 * is not an https address.
 */
function namedProfiles(headers: Headers, meta: unknown): Array<string | undefined> {
  const named: Array<string | undefined> = []
  const header = headers.get('ucp-agent')
  if (header !== null) named.push(agentProfile({ 'ucp-agent': { profile: headerProfile(header) } }))

  const agent = isObject(meta) ? meta['ucp-agent'] : undefined
  if (isObject(agent) && agent.profile != null) named.push(agentProfile(meta as Json))
  return named
}

function headerProfile(header: string): unknown {
  try {
    return parseDictionary(header).get('profile')?.[0]
  } catch {
    return undefined
  }
}

function refusal(id: unknown, code: RefusalCode, content: string): Response {
  const [status, rpcCode] = REFUSALS[code]
  return Response.json(
    {
      jsonrpc: '2.0',
      id: typeof id === 'string' || typeof id === 'number' ? id : null,
      error: {
        code: rpcCode,
        message:
          code === 'invalid_profile_url' ? 'UCP discovery failed' : 'Signature verification failed',
        data: { code, content },
      },
    },
    { status },
  )
}
