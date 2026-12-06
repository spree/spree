import { describe, expect, it } from 'vitest'
import {
  CUSTOM_FIELD_DEFINITION_DEFAULTS,
  customFieldDefinitionSchema,
  customFieldDefinitionValuesToCreateParams,
  fieldTypeSupportsStorefrontWritable,
} from './custom-field-definition'

describe('customFieldDefinitionSchema', () => {
  const choiceForm = (choices: { value: string; label: string }[]) => ({
    ...CUSTOM_FIELD_DEFINITION_DEFAULTS,
    label: 'Zone',
    key: 'zone',
    field_type: 'choice' as const,
    validations: { ...CUSTOM_FIELD_DEFINITION_DEFAULTS.validations, choices },
  })

  it('asks a choice field for at least one choice, each with a distinct value', () => {
    expect(customFieldDefinitionSchema.safeParse(choiceForm([])).success).toBe(false)
    expect(
      customFieldDefinitionSchema.safeParse(
        choiceForm([
          { value: 'a', label: '' },
          { value: 'a', label: '' },
        ]),
      ).success,
    ).toBe(false)
    expect(
      customFieldDefinitionSchema.safeParse(choiceForm([{ value: 'a', label: '' }])).success,
    ).toBe(true)
  })

  it('sends only the rules the field type takes', () => {
    const params = customFieldDefinitionValuesToCreateParams({
      ...CUSTOM_FIELD_DEFINITION_DEFAULTS,
      field_type: 'boolean',
      validations: {
        required: true,
        min: '2',
        max: '',
        regex: '\\d+',
        multiple: true,
        choices: [],
      },
    })

    expect(params.validations).toEqual({ required: true })
    expect(
      customFieldDefinitionValuesToCreateParams({
        ...CUSTOM_FIELD_DEFINITION_DEFAULTS,
        validations: { ...CUSTOM_FIELD_DEFINITION_DEFAULTS.validations, regex: '\\d+' },
      }).validations,
    ).toEqual({ regex: '\\d+' })
    expect(
      customFieldDefinitionValuesToCreateParams(CUSTOM_FIELD_DEFINITION_DEFAULTS).validations,
    ).toBeNull()
  })

  it('sends whether shoppers fill the field in, which JSON and rich text fields cannot offer', () => {
    expect(
      customFieldDefinitionValuesToCreateParams({
        ...CUSTOM_FIELD_DEFINITION_DEFAULTS,
        resource_type: 'order',
        storefront_visible: true,
        storefront_writable: true,
      }).storefront_writable,
    ).toBe(true)
    expect(['short_text', 'json', 'rich_text'].map(fieldTypeSupportsStorefrontWritable)).toEqual([
      true,
      false,
      false,
    ])
  })
})
