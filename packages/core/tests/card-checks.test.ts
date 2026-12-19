import { describe, expect, it } from 'vitest'
import {
  AVS_POSTAL_CODES,
  AVS_STREET_CODES,
  AVS_UNAVAILABLE_CODES,
  AVS_UNVERIFIED_REASON_CODES,
  avsCodeParts,
  CVV_CODE_OUTCOMES,
  CVV_UNAVAILABLE_CODES,
  cvvCodeOutcome,
  normalizeCardCheckCode,
} from '../src'

describe('normalizeCardCheckCode', () => {
  it.each([
    ['m', 'M'],
    [' y ', 'Y'],
    ['', undefined],
    ['  ', undefined],
    [null, undefined],
    [undefined, undefined],
  ])('reads %j as %j', (code, normalized) => {
    expect(normalizeCardCheckCode(code)).toBe(normalized)
  })
})

describe('avsCodeParts', () => {
  it.each([
    ['Y', 'match', 'match'],
    ['A', 'match', 'no_match'],
    ['B', 'match', 'unverified'],
    ['Z', 'no_match', 'match'],
    ['N', 'no_match', 'no_match'],
    ['P', 'unverified', 'match'],
    ['w', 'no_match', 'match'],
    ['R', 'unverified', 'unverified'],
  ] as const)('splits %s into street %s and postal code %s', (code, street, postal) => {
    expect(avsCodeParts(code)).toEqual({ street, postal_code: postal })
  })

  it.each([null, '', ' ', 'YY'])('reads %j as no address code', (code) => {
    expect(avsCodeParts(code)).toBeUndefined()
  })

  it('never lists a code as both a match and a mismatch', () => {
    for (const codes of [AVS_STREET_CODES, AVS_POSTAL_CODES]) {
      const matches = new Set<string>(codes.match)
      expect(codes.no_match.filter((code) => matches.has(code))).toEqual([])
    }
  })

  it('leaves both parts unverified for every reason code', () => {
    for (const code of AVS_UNVERIFIED_REASON_CODES) {
      expect(avsCodeParts(code)).toEqual({ street: 'unverified', postal_code: 'unverified' })
      expect(AVS_UNAVAILABLE_CODES.has(code)).toBe(true)
    }
  })
})

describe('cvvCodeOutcome', () => {
  it.each([
    ['M', 'passed'],
    ['m ', 'passed'],
    ['N', 'failed'],
    ['S', 'failed'],
    ['P', 'unavailable'],
    ['X', 'unavailable'],
    ['Q', undefined],
    ['', undefined],
    [null, undefined],
  ])('reads %j as %j', (code, outcome) => {
    expect(cvvCodeOutcome(code)).toBe(outcome)
  })

  it('agrees with the codes for a check that was not run', () => {
    const unavailable = Object.keys(CVV_CODE_OUTCOMES).filter(
      (code) => CVV_CODE_OUTCOMES[code] === 'unavailable',
    )
    expect(new Set(unavailable)).toEqual(CVV_UNAVAILABLE_CODES)
  })
})
