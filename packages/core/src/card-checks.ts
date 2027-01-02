/**
 * The result codes card gateways report for the address check (AVS) and the
 * security code check (CVV, CVC), as Spree stores them in a payment's
 * `avs_response` and `cvv_response_code`. Meanings follow ActiveMerchant's
 * `AVSResult` and `CVVResult`, which Spree's own risk rules
 * (`Spree::Payment::RISKY_AVS_CODES`, `is_cvv_risky?`) are built on.
 */

/**
 * What a card check came to: it passed, it was run and failed, it could not be
 * run (the issuer or card does not support it, or the issuer's system was
 * down), or no result was reported at all.
 */
export type CardCheckOutcome = 'passed' | 'failed' | 'unavailable' | 'not_checked'

/** How one part of the billing address fared in the address check. */
export type AvsPartResult = 'match' | 'no_match' | 'unverified'

/** How the street line and the postal code each fared in the address check. */
export interface AvsParts {
  street: AvsPartResult
  postal_code: AvsPartResult
}

/**
 * A result code as Spree reads it: trimmed and upper-cased. A blank code is no
 * result at all, as the backend's risk rules treat it, so it reads as
 * `undefined`.
 */
export function normalizeCardCheckCode(code: string | null | undefined): string | undefined {
  return code?.trim().toUpperCase() || undefined
}

/**
 * Address codes for a check that was not run, or only in part: the issuer's
 * system was down, the card or its issuer does not support it, or the street
 * line was not verified. Spree counts them as risky, but nothing was found to
 * be wrong.
 */
export const AVS_UNAVAILABLE_CODES: ReadonlySet<string> = new Set([
  'E',
  'G',
  'I',
  'P',
  'R',
  'S',
  'U',
])

/**
 * Address codes where the issuer checked neither part, each for a reason of
 * its own: E invalid data or not allowed for the card, G issuer outside the US,
 * I not verified, R system unavailable, S not supported, U information
 * unavailable.
 */
export const AVS_UNVERIFIED_REASON_CODES: ReadonlySet<string> = new Set([
  'E',
  'G',
  'I',
  'R',
  'S',
  'U',
])

/** Address codes saying the street line matched, and those saying it did not. */
export const AVS_STREET_CODES = {
  match: ['A', 'B', 'D', 'H', 'J', 'M', 'O', 'Q', 'T', 'V', 'X', 'Y'],
  no_match: ['C', 'K', 'L', 'N', 'W', 'Z'],
} as const satisfies Record<'match' | 'no_match', readonly string[]>

/** Address codes saying the postal code matched, and those saying it did not. */
export const AVS_POSTAL_CODES = {
  match: ['D', 'F', 'H', 'J', 'L', 'M', 'P', 'Q', 'V', 'W', 'X', 'Y', 'Z'],
  no_match: ['A', 'C', 'K', 'N', 'O'],
} as const satisfies Record<'match' | 'no_match', readonly string[]>

/**
 * Security code codes for a check that was not run: P not processed, U the
 * issuer could not process it, X the card does not support it. S (the card has
 * a code but none was sent) is the merchant's omission, so it counts as failed.
 */
export const CVV_UNAVAILABLE_CODES: ReadonlySet<string> = new Set(['P', 'U', 'X'])

/** What each security code result means, as an outcome. */
export const CVV_CODE_OUTCOMES: Readonly<Record<string, Exclude<CardCheckOutcome, 'not_checked'>>> =
  {
    M: 'passed',
    N: 'failed',
    D: 'failed',
    I: 'failed',
    S: 'failed',
    P: 'unavailable',
    U: 'unavailable',
    X: 'unavailable',
  }

function avsPart(code: string, codes: { match: readonly string[]; no_match: readonly string[] }) {
  if (codes.match.includes(code)) return 'match'
  if (codes.no_match.includes(code)) return 'no_match'
  return 'unverified'
}

/**
 * How the street line and the postal code each fared, by address code. A code
 * that does not say leaves that part `unverified`; anything but a single letter
 * is not an address code, and reads as `undefined`.
 */
export function avsCodeParts(code: string | null | undefined): AvsParts | undefined {
  const normalized = normalizeCardCheckCode(code)
  if (normalized?.length !== 1) return undefined

  return {
    street: avsPart(normalized, AVS_STREET_CODES),
    postal_code: avsPart(normalized, AVS_POSTAL_CODES),
  }
}

/** What a security code result means, or `undefined` for a code with no known meaning. */
export function cvvCodeOutcome(
  code: string | null | undefined,
): Exclude<CardCheckOutcome, 'not_checked'> | undefined {
  const normalized = normalizeCardCheckCode(code)
  return normalized ? CVV_CODE_OUTCOMES[normalized] : undefined
}
