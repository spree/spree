import i18n from 'i18next'
import { beforeAll, describe, expect, it } from 'vitest'
import en from '../locales/en.json'
import {
  type CustomFieldRules,
  choiceLabel,
  customFieldValueError,
  invalidCustomFieldValues,
} from './custom-field-values'

// The messages ship in this package's own locale files, which is what lets a
// panel that loads no others (the seller's) show them.
beforeAll(async () => {
  await i18n.init({ lng: 'en', resources: { en: { translation: en } } })
})

const field = (
  field_type: string,
  validations: NonNullable<CustomFieldRules['validations']> = {},
): CustomFieldRules => ({
  field_type,
  validations: {
    required: false,
    min: null,
    max: null,
    regex: null,
    multiple: false,
    choices: [],
    ...validations,
  },
})

describe('customFieldValueError', () => {
  it('checks required only when asked', () => {
    const required = field('short_text', { required: true })

    expect(customFieldValueError(required, '')).toBeNull()
    expect(customFieldValueError(required, '  ', { checkRequired: true })).toBe('Enter a value')
    expect(customFieldValueError(required, 'set', { checkRequired: true })).toBeNull()
  })

  it('checks text length, numbers, dates and date-times against their bounds', () => {
    expect(customFieldValueError(field('short_text', { max: 3 }), 'abcd')).toBe(
      'Use at most 3 characters',
    )
    expect(customFieldValueError(field('number', { min: 1 }), 0)).toBe('Must be at least 1')
    expect(customFieldValueError(field('number', { min: 1 }), 1)).toBeNull()
    expect(customFieldValueError(field('date', { max: '2026-12-31' }), '2027-01-01')).toEqual(
      expect.any(String),
    )
    expect(
      customFieldValueError(
        field('date_time', { min: '2026-10-12T08:00:00Z' }),
        '2026-10-12T07:59:00.000Z',
      ),
    ).toEqual(expect.any(String))
  })

  it('refuses numbers and date-times the server cannot read', () => {
    expect(customFieldValueError(field('number'), Number.POSITIVE_INFINITY)).toEqual(
      expect.any(String),
    )
    expect(customFieldValueError(field('number'), 'abc')).toEqual(expect.any(String))
    expect(customFieldValueError(field('date_time'), 'not a date')).toEqual(expect.any(String))
    expect(customFieldValueError(field('date_time'), '2026-10-12T08:00:00Z')).toBeNull()
  })

  it('checks text against the whole pattern, leaving patterns JavaScript cannot read to the server', () => {
    const code = field('short_text', { regex: '[A-Z]{3}-\\d{4}' })

    expect(customFieldValueError(code, 'ABC-1234')).toBeNull()
    expect(customFieldValueError(code, 'xABC-1234')).toEqual(expect.any(String))
    expect(customFieldValueError(field('short_text', { regex: '(?i)abc' }), 'zzz')).toBeNull()
    expect(customFieldValueError(field('long_text', { regex: '.*$\\n.*' }), 'a\nb')).toBeNull()
  })

  it('refuses a value that is not one of the choices', () => {
    const choice = field('choice', { choices: [{ value: 'a', label: 'A' }], multiple: true })

    expect(customFieldValueError(choice, ['a'])).toBeNull()
    expect(customFieldValueError(choice, ['a', 'z'])).toEqual(expect.any(String))
  })

  it('checks nothing on a field that carries no rules', () => {
    expect(customFieldValueError({ field_type: 'number' }, 'abc')).toBeNull()
  })
})

describe('invalidCustomFieldValues', () => {
  const code = { id: 'code', ...field('short_text', { max: 3 }) }
  const name = { id: 'name', ...field('short_text', { required: true }) }
  const shown = () => true

  it('checks the rules of changed values only, so a value saved under older rules stays', () => {
    const values = { code: 'ABCD', name: 'Acme' }

    expect(invalidCustomFieldValues([code, name], values, () => true, shown)).toEqual([code])
    expect(invalidCustomFieldValues([code, name], values, () => false, shown)).toEqual([])
  })

  it('asks a required field on show for a value, changed or not', () => {
    const values = { code: 'ABC', name: '' }

    expect(invalidCustomFieldValues([code, name], values, () => false, shown)).toEqual([name])
    expect(
      invalidCustomFieldValues(
        [code, name],
        values,
        () => true,
        () => false,
      ),
    ).toEqual([])
  })
})

describe('choiceLabel', () => {
  it('names a choice by its label, and shows a value no longer offered as stored', () => {
    const tier = field('choice', { choices: [{ value: 'gold', label: 'Gold tier' }] })

    expect(choiceLabel(tier, 'gold')).toBe('Gold tier')
    expect(choiceLabel(tier, 'silver')).toBe('silver')
  })
})
