import { describe, expect, it } from 'vitest'
import { getCustomField } from '../src'

const field = (key: string, display_value: string) => ({ key, display_value })

describe('getCustomField', () => {
  it('finds a field by its full key', () => {
    const product = {
      custom_fields: [field('properties.material', 'Cotton'), field('custom.material', 'Wool')],
    }

    expect(getCustomField(product, 'properties.material')?.display_value).toBe('Cotton')
  })

  it('does not match a full key in another namespace', () => {
    const product = { custom_fields: [field('details.brand', 'Acme')] }

    expect(getCustomField(product, 'custom.brand')).toBeUndefined()
  })

  it('finds a key without a namespace in any namespace', () => {
    const product = { custom_fields: [field('details.brand', 'Acme')] }

    expect(getCustomField(product, 'brand')?.display_value).toBe('Acme')
  })

  it('prefers the custom namespace for a key without one', () => {
    const product = {
      custom_fields: [field('details.brand', 'Acme'), field('custom.brand', 'Globex')],
    }

    expect(getCustomField(product, 'brand')?.display_value).toBe('Globex')
  })

  it('takes the first match when none is in the custom namespace', () => {
    const product = {
      custom_fields: [field('details.brand', 'Acme'), field('seo.brand', 'Globex')],
    }

    expect(getCustomField(product, 'brand')?.display_value).toBe('Acme')
  })

  it('does not match a key that only ends with the one asked for', () => {
    const product = { custom_fields: [field('custom.sub_brand', 'Acme')] }

    expect(getCustomField(product, 'brand')).toBeUndefined()
  })

  it('reads a list of custom fields as well as a record', () => {
    expect(getCustomField([field('custom.brand', 'Acme')], 'brand')?.display_value).toBe('Acme')
  })

  it('returns undefined when custom fields were not expanded', () => {
    expect(getCustomField({}, 'brand')).toBeUndefined()
    expect(getCustomField({ custom_fields: null }, 'brand')).toBeUndefined()
    expect(getCustomField(null, 'brand')).toBeUndefined()
    expect(getCustomField(undefined, 'brand')).toBeUndefined()
  })
})
