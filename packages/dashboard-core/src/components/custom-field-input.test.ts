import i18n from 'i18next'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { beforeAll, describe, expect, it } from 'vitest'
import type { CustomFieldRules } from '../lib/custom-field-values'
import en from '../locales/en.json'
import { CustomFieldInput, type CustomFieldInputProps } from './custom-field-input'

beforeAll(async () => {
  await i18n.init({ lng: 'en', resources: { en: { translation: en } } })
})

function render(
  field: CustomFieldRules,
  value: unknown,
  props: Partial<CustomFieldInputProps> = {},
) {
  return renderToStaticMarkup(
    createElement(CustomFieldInput, {
      id: 'field',
      ariaLabel: 'Field',
      field,
      value,
      onChange: () => {},
      ...props,
    }),
  )
}

describe('CustomFieldInput', () => {
  it('picks the input by the field type', () => {
    expect(render({ field_type: 'number' }, 12.5)).toMatch(/<input[^>]*type="number"/)
    expect(render({ field_type: 'long_text' }, 'Notes')).toContain('<textarea')
    expect(render({ field_type: 'boolean' }, true)).toMatch(/role="switch"[^>]*aria-checked="true"/)
  })

  it('shows a chosen value by its label, and one no longer offered as stored', () => {
    const tier: CustomFieldRules = {
      field_type: 'choice',
      validations: { choices: [{ value: 'gold', label: 'Gold tier' }] },
    }

    expect(render(tier, 'gold')).toContain('Gold tier')
    expect(render(tier, 'silver')).toContain('silver')
    expect(
      render({ ...tier, validations: { ...tier.validations, multiple: true } }, ['gold']),
    ).toContain('Gold tier')
  })

  // The seller panel mounts no store provider and passes the zone it reads dates in.
  it('renders a date picker with no store provider mounted', () => {
    expect(render({ field_type: 'date' }, null)).toContain('Pick a date')
    expect(render({ field_type: 'date' }, '2026-12-15')).toContain('December 15th, 2026')
    expect(
      render({ field_type: 'date_time' }, '2026-12-15T23:30:00Z', { timezone: 'Asia/Tokyo' }),
    ).toContain('December 16th, 2026')
  })
})
