import { isIPv6 } from 'node:net'
import type { Json } from '../json'
import { isObject } from '../json'
import { guardedFetch } from './guarded-fetch'

/** The size the specification says a limit must not go below. */
const MAX_PROFILE_BYTES = 128 * 1024
const FETCH_TIMEOUT_MS = 5_000
/**
 * The shortest time the specification allows. Anyone can use up an origin's
 * one refresh, so this is also how long they can hide a key an agent just added.
 */
const PROFILE_TTL_MS = 60_000
/** A profile that could not be read is not asked for again at once. */
const FAILURE_TTL_MS = 30_000
const MAX_PROFILES = 100
/** How many fetches may be open at once, for all callers together. */
export const MAX_OPEN_FETCHES = 50
/** The specification allows one forced refresh per origin in this time. */
const REFRESH_INTERVAL_MS = 60_000
const MAX_REFRESHED_ORIGINS = 1_000
/** How many different profile addresses one caller may make this instance fetch in a minute. */
export const MAX_ADDRESSES_PER_CALLER = 10
const CALLER_WINDOW_MS = 60_000
/** Past this many callers in a minute no new one is served, so the count itself stays small. */
const MAX_CALLERS = 10_000

export interface AgentProfiles {
  /** The profile at an address, or null when it cannot be fetched, or when this caller or all together asked for too many. */
  read(address: string, callerAddress: string): Promise<Json | null>
  /**
   * The profile fetched again, for a key the kept copy does not list. One
   * fetched since `since`, by this call or another, is answered as it is. Null
   * when its origin was refreshed within the last minute, or when it cannot be
   * fetched.
   */
  refresh(address: string, callerAddress: string, since: number): Promise<Json | null>
}

interface Entry {
  profile: Promise<Json | null>
  fetchedAt: number
  expiresAt: number
}

/**
 * Agents' UCP profiles, read through the guarded fetcher and kept in memory.
 * The address comes from the caller, so every bound here is on what a caller
 * can make the storefront's server do.
 */
export function createAgentProfiles(): AgentProfiles {
  // In the order they were last used, the oldest first.
  const entries = new Map<string, Entry>()
  const refreshedAt = new Map<string, number>()
  const withinCallerLimit = callerLimit()
  let openFetches = 0
  const mayFetch = (callerAddress: string, key: string) =>
    openFetches < MAX_OPEN_FETCHES && withinCallerLimit(callerAddress, key)

  const fetchInto = (key: string, kept?: Entry): Promise<Json | null> => {
    const now = Date.now()
    openFetches += 1
    const fetched = fetchProfile(key).finally(() => {
      openFetches -= 1
    })
    const entry: Entry = {
      // A failed refresh must not take away the copy that worked, not even
      // from a call that waited for it.
      profile: kept ? fetched.then((profile) => profile ?? kept.profile) : fetched,
      fetchedAt: now,
      expiresAt: now + PROFILE_TTL_MS,
    }
    fetched.then((profile) => {
      if (!profile) entry.expiresAt = kept?.expiresAt ?? Date.now() + FAILURE_TTL_MS
    })
    keep(entries, key, entry, MAX_PROFILES)
    return fetched
  }

  return {
    async read(address, callerAddress) {
      const key = profileKey(address)
      const kept = entries.get(key)
      if (kept && kept.expiresAt > Date.now()) {
        keep(entries, key, kept, MAX_PROFILES)
        return kept.profile
      }
      return mayFetch(callerAddress, key) ? fetchInto(key) : null
    },

    async refresh(address, callerAddress, since) {
      const key = profileKey(address)
      const kept = entries.get(key)
      if (kept && kept.fetchedAt >= since) return kept.profile

      const { origin } = new URL(key)
      const last = refreshedAt.get(origin)
      if (last !== undefined && Date.now() - last < REFRESH_INTERVAL_MS) return null
      if (!mayFetch(callerAddress, key)) return null

      keep(refreshedAt, origin, Date.now(), MAX_REFRESHED_ORIGINS)
      return fetchInto(key, kept)
    },
  }
}

async function fetchProfile(address: string): Promise<Json | null> {
  const result = await guardedFetch(address, {
    maxBytes: MAX_PROFILE_BYTES,
    timeoutMs: FETCH_TIMEOUT_MS,
  })
  if (!result.ok || result.status < 200 || result.status > 299) return null
  try {
    const profile = JSON.parse(result.body)
    return isObject(profile) ? profile : null
  } catch {
    return null
  }
}

/** One key for addresses that fetch the same document: a fragment is never sent. */
function profileKey(address: string): string {
  const url = new URL(address)
  url.hash = ''
  return url.href
}

/** Puts a value last in a map that holds at most `limit`, dropping the first. */
function keep<Value>(map: Map<string, Value>, key: string, value: Value, limit: number): void {
  map.delete(key)
  map.set(key, value)
  if (map.size > limit) map.delete(map.keys().next().value as string)
}

function callerLimit(): (callerAddress: string, key: string) => boolean {
  let addresses = new Map<string, Set<string>>()
  let windowEnds = 0

  return (callerAddress, key) => {
    if (Date.now() >= windowEnds) {
      addresses = new Map()
      windowEnds = Date.now() + CALLER_WINDOW_MS
    }
    const caller = callerKey(callerAddress)
    const asked = addresses.get(caller) ?? new Set<string>()
    if (asked.has(key)) return true
    if (asked.size >= MAX_ADDRESSES_PER_CALLER) return false
    if (!addresses.has(caller) && addresses.size >= MAX_CALLERS) return false

    addresses.set(caller, asked.add(key))
    return true
  }
}

/**
 * Who a caller counts as. One host usually holds a whole IPv6 /64, so its
 * first four groups stand for it; an IPv4 address written as IPv6 is the
 * IPv4 one.
 */
export function callerKey(address: string): string {
  if (!isIPv6(address)) return address
  // The URL parser writes every form of an address one way.
  const canonical = new URL(`http://[${address.replace(/%.*$/, '')}]`).hostname.slice(1, -1)
  const mapped = /^::ffff:([0-9a-f]+):([0-9a-f]+)$/.exec(canonical)
  if (mapped) {
    return mapped
      .slice(1)
      .map((group) => Number.parseInt(group, 16))
      .flatMap((group) => [group >> 8, group & 255])
      .join('.')
  }

  const [head, tail] = canonical.split('::').map((part) => (part ? part.split(':') : []))
  const groups = tail ? [...head, ...Array(8 - head.length - tail.length).fill('0'), ...tail] : head
  return groups.slice(0, 4).join(':')
}
