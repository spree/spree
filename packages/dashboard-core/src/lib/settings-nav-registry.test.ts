import { describe, expect, it } from 'vitest'
import {
  canSeeSettingsEntry,
  filterSettingsByQuery,
  listedSettingsEntries,
  type SettingsNavEntry,
} from './settings-nav-registry'

const entry = (overrides: Partial<SettingsNavEntry>): SettingsNavEntry => ({
  key: 'settings.example',
  label: 'Example',
  path: '/example',
  group: 'store',
  ...overrides,
})

const allowing =
  (...subjects: string[]) =>
  (_action: string, subject: string) =>
    subjects.includes(subject)

describe('canSeeSettingsEntry', () => {
  it('shows an entry without a subject to everyone', () => {
    expect(canSeeSettingsEntry(entry({}), allowing())).toBe(true)
  })

  it('checks a single subject', () => {
    expect(canSeeSettingsEntry(entry({ subject: 'tax_rate' }), allowing('tax_rate'))).toBe(true)
    expect(canSeeSettingsEntry(entry({ subject: 'tax_rate' }), allowing())).toBe(false)
  })

  // A page of tabs is reachable through any one of them.
  it('shows an entry with several subjects when any one is allowed', () => {
    const taxes = entry({ subjects: ['tax_category', 'tax_rate', 'tax_exemption_reason'] })

    expect(canSeeSettingsEntry(taxes, allowing('tax_exemption_reason'))).toBe(true)
    expect(canSeeSettingsEntry(taxes, allowing('product'))).toBe(false)
  })
})

describe('listedSettingsEntries', () => {
  const entries = [entry({ key: 'settings.webhooks', group: 'developer' })]
  const page = { key: 'settings.developer', label: 'Developer tools', path: '/developer' }

  it('lists the entries of a group without a page', () => {
    expect(listedSettingsEntries({ key: 'developer', label: 'Developer' }, entries, '')).toBe(
      entries,
    )
  })

  it('lists the page of a group that has one', () => {
    const listed = listedSettingsEntries(
      { key: 'developer', label: 'Developer', page },
      entries,
      ' ',
    )
    expect(listed.map(({ key }) => key)).toEqual(['settings.developer'])
  })

  it('looks past the page while searching', () => {
    expect(
      listedSettingsEntries({ key: 'developer', label: 'Developer', page }, entries, 'hook'),
    ).toBe(entries)
  })
})

describe('filterSettingsByQuery', () => {
  const webhooks = entry({ key: 'settings.webhooks', label: 'Webhooks', group: 'developer' })
  const origins = entry({ key: 'settings.origins', label: 'Allowed origins', group: 'developer' })
  const page = { key: 'settings.developer', label: 'Developer tools', path: '/developer' }
  const snapshot = {
    groups: [
      { group: { key: 'developer', label: 'Developer', page }, entries: [webhooks, origins] },
    ],
    all: [webhooks, origins],
  }
  const found = (query: string) =>
    filterSettingsByQuery(snapshot, query, (key) => key).all.map(({ key }) => key)

  it('finds every entry of a group by the name of its page', () => {
    expect(found('developer tools')).toEqual(['settings.webhooks', 'settings.origins'])
  })

  it('finds one entry by its own name', () => {
    expect(found('webhooks')).toEqual(['settings.webhooks'])
  })
})
