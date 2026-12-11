import type { TFunction } from 'i18next'
import { describe, expect, it } from 'vitest'
import {
  addressCheck,
  addressDetail,
  cardCheckNextSteps,
  checkNextStep,
  failureReason,
  gatewayRefusals,
  riskyCardChecks,
  securityCodeCheck,
  securityCodeDetail,
} from './payment-sheet'

describe('securityCodeCheck', () => {
  it.each([
    [null, false, 'not_checked'],
    [' ', false, 'not_checked'],
    ['M', false, 'passed'],
    ['N', true, 'failed'],
    ['D', true, 'failed'],
    ['I', true, 'failed'],
    ['P', true, 'unavailable'],
    ['S', true, 'failed'],
    ['U', true, 'unavailable'],
    ['X', true, 'unavailable'],
    ['x ', true, 'unavailable'],
    ['', true, 'failed'],
    [null, true, 'failed'],
  ] as const)('reads %s (risky: %s) as %s', (code, risky, outcome) => {
    expect(securityCodeCheck({ cvv_response_code: code, cvv_risky: risky })).toBe(outcome)
  })
})

describe('addressCheck', () => {
  it.each([
    [null, false, 'not_checked'],
    [' ', false, 'not_checked'],
    ['Y', false, 'passed'],
    ['N', true, 'failed'],
    ['A', true, 'failed'],
    ['Z', true, 'failed'],
    ['C', true, 'failed'],
    ['W', true, 'failed'],
    ['E', true, 'unavailable'],
    ['G', true, 'unavailable'],
    ['I', true, 'unavailable'],
    ['P', true, 'unavailable'],
    ['R', true, 'unavailable'],
    ['S', true, 'unavailable'],
    ['U', true, 'unavailable'],
    ['u', true, 'unavailable'],
    ['', true, 'failed'],
  ] as const)('reads %s (risky: %s) as %s', (code, risky, outcome) => {
    expect(addressCheck({ avs_response: code, avs_risky: risky })).toBe(outcome)
  })
})

describe('securityCodeDetail', () => {
  it.each([
    [null, false, 'not_checked'],
    ['M', false, 'M'],
    ['m ', false, 'M'],
    ['N', true, 'N'],
    ['S', true, 'S'],
    ['P', true, 'P'],
    ['X', true, 'X'],
    // An unknown code, or one that disagrees with the risk flag, falls back
    // to the outcome so the explanation never contradicts the badge.
    ['Q', true, 'failed'],
    ['N', false, 'passed'],
    ['M', true, 'failed'],
    [null, true, 'failed'],
  ] as const)('explains %s (risky: %s) as %s', (code, risky, key) => {
    expect(securityCodeDetail({ cvv_response_code: code, cvv_risky: risky })).toBe(key)
  })
})

describe('addressDetail', () => {
  it.each([
    ['Y', false, 'match', 'match'],
    ['A', true, 'match', 'no_match'],
    ['B', false, 'match', 'unverified'],
    ['Z', true, 'no_match', 'match'],
    ['N', true, 'no_match', 'no_match'],
    ['P', true, 'unverified', 'match'],
    ['w', true, 'no_match', 'match'],
  ] as const)(
    'splits %s (risky: %s) into street %s and postal code %s',
    (code, risky, street, postal) => {
      expect(addressDetail({ avs_response: code, avs_risky: risky })).toEqual({
        parts: { street, postal_code: postal },
      })
    },
  )

  it.each([
    [null, false, 'not_checked'],
    ['', true, 'failed'],
    ['I', true, 'I'],
    ['R', true, 'R'],
    ['G', true, 'G'],
    ['U', true, 'U'],
    ['E', true, 'E'],
    ['S', true, 'S'],
    ['3', true, 'failed'],
    ['YY', false, 'passed'],
    // Risky, but neither part mismatched: the outcome, not "postal matched".
    ['F', true, 'failed'],
  ] as const)('gives %s (risky: %s) the reason %s', (code, risky, reason) => {
    expect(addressDetail({ avs_response: code, avs_risky: risky })).toEqual({ reason })
  })
})

describe('checkNextStep', () => {
  it.each([
    ['address', 'failed', 'address_failed'],
    ['security_code', 'failed', 'security_code_failed'],
    ['address', 'unavailable', 'unavailable'],
    ['security_code', 'passed', null],
    ['address', 'not_checked', null],
  ] as const)('for a %s check that %s suggests %s', (check, outcome, step) => {
    expect(checkNextStep(check, outcome)).toBe(step)
  })
})

describe('cardCheckNextSteps', () => {
  const payment = { avs_response: 'Y', avs_risky: false, cvv_response_code: 'M', cvv_risky: false }

  it('suggests nothing when both checks passed', () => {
    expect(cardCheckNextSteps(payment)).toEqual({ address: null, security_code: null })
  })

  it('gives the shared advice once when neither check could be run', () => {
    expect(
      cardCheckNextSteps({
        avs_response: 'R',
        avs_risky: true,
        cvv_response_code: 'P',
        cvv_risky: true,
      }),
    ).toEqual({ address: null, security_code: 'unavailable' })
  })

  it('keeps the address advice when only the address check could not be run', () => {
    expect(cardCheckNextSteps({ ...payment, avs_response: 'R', avs_risky: true })).toEqual({
      address: 'unavailable',
      security_code: null,
    })
  })

  it('advises on each failed check', () => {
    expect(
      cardCheckNextSteps({
        avs_response: 'N',
        avs_risky: true,
        cvv_response_code: 'N',
        cvv_risky: true,
      }),
    ).toEqual({ address: 'address_failed', security_code: 'security_code_failed' })
  })
})

describe('riskyCardChecks', () => {
  const payment = {
    avs_response: 'Y',
    avs_risky: false,
    cvv_response_code: 'M',
    cvv_risky: false,
  }

  it('is null when neither check is risky', () => {
    expect(riskyCardChecks(payment)).toBeNull()
  })

  it('is unavailable when the only risky check was not run', () => {
    expect(riskyCardChecks({ ...payment, cvv_response_code: 'P', cvv_risky: true })).toBe(
      'unavailable',
    )
  })

  it('is failed when a risky check has a blank code', () => {
    expect(riskyCardChecks({ ...payment, cvv_response_code: '', cvv_risky: true })).toBe('failed')
  })

  it('is failed when either check failed, even if the other was not run', () => {
    expect(
      riskyCardChecks({
        avs_response: 'U',
        avs_risky: true,
        cvv_response_code: 'N',
        cvv_risky: true,
      }),
    ).toBe('failed')
  })
})

describe('gatewayRefusals', () => {
  it('reads the messages Spree records, oldest first, with the codes the gateway gave', () => {
    const metadata = {
      gateway_processing_errors: [
        { message: 'Card declined' },
        { message: 'Insufficient funds', code: 'insufficient_funds' },
        { message: 'Refused', code: ' ' },
        { code: '6' },
      ],
    }

    expect(gatewayRefusals({ metadata })).toEqual([
      { message: 'Card declined' },
      { message: 'Insufficient funds', code: 'insufficient_funds' },
      { message: 'Refused' },
      { code: '6' },
    ])
  })

  it.each([
    ['no metadata key', {}],
    ['a value that is not a list', { gateway_processing_errors: 'declined' }],
    [
      'entries without a message or a code',
      { gateway_processing_errors: [null, 'x', {}, { message: 1 }] },
    ],
    ['blank messages and codes', { gateway_processing_errors: [{ message: ' ', code: ' ' }] }],
  ])('reads nothing from %s', (_case, metadata) => {
    expect(gatewayRefusals({ metadata })).toEqual([])
  })
})

describe('failureReason', () => {
  const t = ((key: string, options: { defaultValue: string }) =>
    `${key}|${options.defaultValue}`) as unknown as TFunction

  it('names the reason and explains it', () => {
    expect(failureReason({ failure_kind: 'insufficient_funds' }, t)).toEqual({
      reason: 'admin.orders.payment_failure_kinds.insufficient_funds|insufficient funds',
      description: 'admin.orders.payment_failure_descriptions.insufficient_funds|',
    })
  })

  it('leaves the explanation out when there is none', () => {
    const labelOnly = ((key: string, options: { defaultValue: string }) =>
      key.includes('descriptions') ? options.defaultValue : key) as unknown as TFunction
    expect(failureReason({ failure_kind: 'declined' }, labelOnly)).toEqual({
      reason: 'admin.orders.payment_failure_kinds.declined',
    })
  })

  it('reads nothing when no reason was recorded', () => {
    expect(failureReason({ failure_kind: null }, t)).toBeNull()
  })
})
