import type { AgentPaymentRequirement } from '@spree/admin-sdk'
import i18n from 'i18next'
import { beforeAll, describe, expect, it } from 'vitest'
import en from '../../../locales/en.json'
import { requirementText } from './requirements'

function text(code: string, status: AgentPaymentRequirement['status']) {
  return requirementText({ code, status, message: 'From the provider.', url: null })
}

describe('requirementText', () => {
  beforeAll(async () => {
    await i18n.init({ lng: 'en', resources: { en: { translation: en } } })
  })

  it('words a code by its status', () => {
    expect(text('stripe_profile', 'met')).toBe('Your Stripe profile is ready.')
    expect(text('stripe_profile', 'unmet')).toBe('Create a Stripe profile for this account.')
  })

  it('uses one wording for a code that reads the same in any status', () => {
    expect(text('stripe_agents', 'unknown')).toMatch(/^Connect each AI agent/)
  })

  it("shows the provider's message for a code it has no words for", () => {
    expect(text('stripe_profile_unreadable', 'unmet')).toBe('From the provider.')
  })
})
