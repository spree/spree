import { describe, expect, it } from 'vitest'
import { type CustomFieldType, customFieldValue, translated } from '../src/db'

describe('customFieldValue', () => {
  const read = (fieldType: CustomFieldType, value: string | null, multiple = false) =>
    customFieldValue({ fieldType, value, customFieldDefinition: { validations: { multiple } } })

  it('gives a list only for a field that takes several choices', () => {
    expect(read('choice', 'matte')).toBe('matte')
    expect(read('choice', '["matte"]')).toBe('matte')
    expect(read('choice', 'matte', true)).toEqual(['matte'])
  })

  it('gives the text when the JSON is not valid, and keeps a JSON null', () => {
    expect(read('json', '{oops')).toBe('{oops')
    expect(read('json', 'null')).toBeNull()
  })

  it('gives null for a field without a value, and text for a type of an extension', () => {
    expect(read('short_text', null)).toBeNull()
    expect(read('color' as CustomFieldType, '#fff')).toBe('#fff')
  })
})

describe('translated', () => {
  const at = new Date(0)
  const row = {
    name: 'Lamp',
    description: 'Bright',
    createdAt: new Date(),
    translations: [
      { locale: 'pt', name: 'Lâmpada', description: 'Clara', createdAt: at },
      { locale: 'pt-BR', name: 'Luminária', description: ' ', createdAt: at },
    ],
  }

  it('falls back from the region to the language, and then to the record', () => {
    expect(translated(row, 'pt-BR')).toMatchObject({ name: 'Luminária', description: 'Clara' })
    expect(translated(row, 'de')).toEqual(row)
  })

  it('falls back through every part of a locale', () => {
    const chinese = { ...row, translations: [{ locale: 'zh-Hant', name: '燈', createdAt: at }] }
    expect(translated(chinese, 'zh-Hant-TW').name).toBe('燈')
  })

  it('falls back to a default language that is itself a translation', () => {
    const renamed = {
      ...row,
      translations: [...row.translations, { locale: 'en', name: 'Desk lamp', createdAt: at }],
    }
    expect(translated(translated(renamed, 'en'), 'de').name).toBe('Desk lamp')
    expect(translated(translated(renamed, 'en'), 'pt').name).toBe('Lâmpada')
  })

  it('changes nothing but the text', () => {
    expect(translated(row, 'pt').createdAt).toBe(row.createdAt)
    expect(row.name).toBe('Lamp')
  })
})
