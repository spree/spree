import { lookup } from 'node:dns'
import { request } from 'node:https'
import { isIP, type LookupFunction } from 'node:net'
import { isPublicAddress } from './public-address'

/** Why a fetch was refused or failed. A server's error status is not one: read it from `status`. */
export type FetchError =
  | 'invalid_url'
  | 'private_address'
  | 'unresolved_host'
  | 'redirect'
  | 'too_large'
  | 'timeout'
  | 'connection_failed'

export type FetchResult =
  | { ok: true; status: number; body: string }
  | { ok: false; error: FetchError }

export interface GuardedFetchOptions {
  /** A longer body is refused. */
  maxBytes: number
  /** How long the whole request may take, from the name's lookup to the last byte. */
  timeoutMs: number
}

class PrivateAddress extends Error {}

/**
 * How many lookups may run at once in this process. A lookup cannot be
 * cancelled, so a slow one goes on after its fetch timed out, and the whole
 * process shares the few threads they run on.
 */
export const MAX_OPEN_LOOKUPS = 50
let openLookups = 0

/**
 * The only way the package fetches an address a caller supplied: `https` to a
 * public address, no redirect followed, within a time and a size limit. The
 * twin of `Spree::GuardedFetch` in Rails. A refusal or a failure is a result,
 * never an exception.
 *
 * The connection goes to the very address that was checked, so a name that
 * changes its answer after a check cannot lead to a private one. No setting
 * allows an internal address.
 */
export async function guardedFetch(
  address: string,
  { maxBytes, timeoutMs }: GuardedFetchOptions,
): Promise<FetchResult> {
  let url: URL
  try {
    url = new URL(address)
  } catch {
    return { ok: false, error: 'invalid_url' }
  }
  if (url.protocol !== 'https:' || url.username || url.password) {
    return { ok: false, error: 'invalid_url' }
  }
  // Node connects to a literal address without a lookup, so it is checked here.
  const host = url.hostname.replace(/^\[|\]$/g, '')
  if (isIP(host) !== 0 && !isPublicAddress(host)) return { ok: false, error: 'private_address' }

  const signal = AbortSignal.timeout(timeoutMs)
  return new Promise((resolve) => {
    const fail = (error: unknown) => resolve({ ok: false, error: reason(error, signal) })
    let answered = false
    const outgoing = request(
      url,
      {
        // A connection of its own: a pooled one would skip the lookup, and the
        // default agent may be set to go through a proxy.
        agent: false,
        lookup: publicLookup,
        rejectUnauthorized: true,
        headers: { accept: 'application/json', 'user-agent': 'Spree' },
        signal,
      },
      async (response) => {
        answered = true
        const settle = (result: FetchResult) => {
          resolve(result)
          outgoing.destroy()
        }
        const status = response.statusCode ?? 0
        if (status >= 300 && status <= 399) return settle({ ok: false, error: 'redirect' })
        if (Number(response.headers['content-length']) > maxBytes)
          return settle({ ok: false, error: 'too_large' })

        const chunks: Buffer[] = []
        let size = 0
        try {
          for await (const chunk of response) {
            size += chunk.length
            if (size > maxBytes) return settle({ ok: false, error: 'too_large' })
            chunks.push(chunk)
          }
        } catch (error) {
          return fail(error)
        }
        settle({ ok: true, status, body: Buffer.concat(chunks).toString('utf8') })
      },
    )
    // Stays on after the promise settles: destroying the request may emit once more.
    outgoing.on('error', fail)
    // A switch of protocols (101) closes the request with no response and no error.
    outgoing.on('close', () => {
      if (!answered) fail(undefined)
    })
    outgoing.end()
  })
}

/** Resolves a name as a connection opens, leaving only its public addresses to connect to. */
const publicLookup: LookupFunction = (hostname, options, callback) => {
  if (openLookups >= MAX_OPEN_LOOKUPS) {
    const error = Object.assign(new Error('Too many lookups'), { code: 'EAI_AGAIN' })
    // A connection expects its lookup to answer later, not within the call.
    process.nextTick(callback, error, '', 0)
    return
  }
  openLookups += 1
  lookup(hostname, { ...options, all: true }, (error, addresses) => {
    openLookups -= 1
    if (error) return callback(error, '', 0)

    const allowed = addresses.filter(({ address }) => isPublicAddress(address))
    if (allowed.length === 0) return callback(new PrivateAddress(), '', 0)
    if (options.all) return callback(null, allowed)
    callback(null, allowed[0].address, allowed[0].family)
  })
}

function reason(error: unknown, signal: AbortSignal): FetchError {
  if (signal.aborted) return 'timeout'
  if (error instanceof PrivateAddress) return 'private_address'
  const code = (error as NodeJS.ErrnoException | undefined)?.code
  return code === 'ENOTFOUND' || code === 'EAI_AGAIN' ? 'unresolved_host' : 'connection_failed'
}
