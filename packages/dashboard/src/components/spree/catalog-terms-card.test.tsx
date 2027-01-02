import type { CatalogProductTerm } from '@spree/admin-sdk'
import type { ReactElement } from 'react'
import type { UseFormReturn } from 'react-hook-form'
import { describe, expect, it } from 'vitest'
import type { CatalogFormValues, StagedProductTerms } from '../../schemas/catalog'
import { catalogTermColumns, savedTermLookup } from './catalog-terms-card'

type InputElement = ReactElement<{ onChange: (event: { target: { value: string } }) => void }>
type Cells = ReactElement<{ children: ReactElement<{ children: [InputElement, unknown] }>[] }>

const headers = {
  minimum: 'Min',
  multiple: 'Multiple',
  minimumLabel: 'Minimum order quantity',
  multipleLabel: 'Order multiple',
  minimumHelp: '',
  multipleHelp: '',
  invalid: 'Invalid',
  mixed: 'Mixed',
  defaultHint: 'Default',
}

// One saved product row, and what the form has staged for it so far.
function setup(saved: { minimum: number | null; multiple: number | null; mixed?: boolean }) {
  let terms: StagedProductTerms = {}
  const form = {
    watch: (name: string) => (name === 'staged_terms' ? terms : ''),
    setValue: (_name: string, value: StagedProductTerms) => {
      terms = value
    },
  } as unknown as UseFormReturn<CatalogFormValues>
  const quantity_rule = {
    minimum_order_quantity: saved.minimum,
    order_multiple: saved.multiple,
    mixed: saved.mixed ?? false,
  } as CatalogProductTerm

  return {
    // Builds the cells again for each edit, as a render between two edits does.
    type: (column: 'minimum' | 'multiple', value: string) => {
      const { renderCells } = catalogTermColumns({
        form,
        canEdit: true,
        savedTermFor: savedTermLookup([{ id: 'prod_1', quantity_rule }]),
        headers,
      })
      const cells = (renderCells({ id: 'prod_1' }) as Cells).props.children
      const [input] = cells[column === 'minimum' ? 0 : 1].props.children
      input.props.onChange({ target: { value } })
    },
    staged: () => terms.prod_1,
  }
}

describe('catalogTermColumns', () => {
  it('keeps the saved value of the field that was not edited', () => {
    const minimum = setup({ minimum: 3, multiple: 3 })
    minimum.type('minimum', '6')
    expect(minimum.staged()).toMatchObject({ minimum_order_quantity: '6', order_multiple: '3' })

    const multiple = setup({ minimum: 3, multiple: 3 })
    multiple.type('multiple', '')
    expect(multiple.staged()).toMatchObject({ minimum_order_quantity: '3', order_multiple: '' })
  })

  it('builds a second edit on the first, not on the saved values', () => {
    const { type, staged } = setup({ minimum: 3, multiple: 3 })
    type('minimum', '')
    type('multiple', '2')
    expect(staged()).toMatchObject({ minimum_order_quantity: '', order_multiple: '2' })
  })

  it('states one pair for a product whose variants disagree', () => {
    // The variants share a minimum of 3 but not a multiple, which arrives blank.
    const { type, staged } = setup({ minimum: 3, multiple: null, mixed: true })
    type('multiple', '2')
    expect(staged()).toEqual({ minimum_order_quantity: '3', order_multiple: '2', mixed: false })
  })
})
