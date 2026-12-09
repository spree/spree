import type { OptionType } from '@spree/admin-sdk'
import { describe, expect, it } from 'vitest'
import {
  autoExpandIndex,
  blankVariant,
  composeOptionsText,
  generateVariantCombinations,
  orphanTimes,
  pendingOrphans,
  pendingTimes,
  reconcileVariants,
  type SelectedOptionType,
  settleOrphans,
  stillPending,
} from './variants-matrix'

// composeOptionsText only reads name/label/position/option_values; cast minimal
// fixtures rather than fabricating timestamps + ids that the helper ignores.
const COLOR = {
  name: 'color',
  label: 'Color',
  position: 0,
  option_values: [
    { name: 'red', label: 'Red' },
    { name: 'matte-black', label: 'Matte Black' },
  ],
} as OptionType

const SIZE = {
  name: 'size',
  label: 'Size',
  position: 1,
  option_values: [
    { name: 'xs', label: 'XS' },
    { name: 'l', label: 'L' },
  ],
} as OptionType

const MATERIAL = {
  name: 'material',
  label: 'Material',
  position: 2,
  option_values: [{ name: 'steel', label: 'Steel' }],
} as OptionType

describe('composeOptionsText', () => {
  it('returns an empty string when there are no options', () => {
    expect(composeOptionsText([], [COLOR, SIZE])).toBe('')
  })

  it('formats a single option as "Type: Value"', () => {
    expect(composeOptionsText([{ name: 'color', value: 'red' }], [COLOR])).toBe('Color: Red')
  })

  it('joins multiple options with ", " in input order', () => {
    expect(
      composeOptionsText(
        [
          { name: 'color', value: 'matte-black' },
          { name: 'size', value: 'xs' },
        ],
        [COLOR, SIZE],
      ),
    ).toBe('Color: Matte Black, Size: XS')
  })

  it('falls back to the type slug when the option type is not in the registry', () => {
    expect(composeOptionsText([{ name: 'material', value: 'steel' }], [COLOR])).toBe(
      'material: steel',
    )
  })

  it('falls back to the value slug when the value is not in the registry', () => {
    expect(composeOptionsText([{ name: 'color', value: 'fuchsia' }], [COLOR])).toBe(
      'Color: fuchsia',
    )
  })

  it('falls back per-component when the type matches but option_values is missing', () => {
    const colorNoValues = { name: 'color', label: 'Color' } as OptionType
    expect(composeOptionsText([{ name: 'color', value: 'red' }], [colorNoValues])).toBe(
      'Color: red',
    )
  })

  it('handles registry-empty input by returning bare slugs', () => {
    expect(
      composeOptionsText(
        [
          { name: 'color', value: 'red' },
          { name: 'size', value: 'xs' },
        ],
        [],
      ),
    ).toBe('color: red, size: xs')
  })

  it('reorders by option-type position regardless of input order (backend parity)', () => {
    expect(
      composeOptionsText(
        [
          { name: 'size', value: 'l' },
          { name: 'color', value: 'red' },
        ],
        [COLOR, SIZE],
      ),
    ).toBe('Color: Red, Size: L')
  })

  it('uses Oxford "and" for three or more options (matches Rails to_sentence)', () => {
    expect(
      composeOptionsText(
        [
          { name: 'color', value: 'red' },
          { name: 'size', value: 'l' },
          { name: 'material', value: 'steel' },
        ],
        [COLOR, SIZE, MATERIAL],
      ),
    ).toBe('Color: Red, Size: L, and Material: Steel')
  })

  it('appends unknown-type options after registry-known ones in input order', () => {
    expect(
      composeOptionsText(
        [
          { name: 'finish', value: 'matte' },
          { name: 'color', value: 'red' },
          { name: 'pattern', value: 'striped' },
        ],
        [COLOR],
      ),
    ).toBe('Color: Red, finish: matte, and pattern: striped')
  })
})

describe('autoExpandIndex', () => {
  const row = (id: string, values: string[] = []): SelectedOptionType => ({
    id,
    name: id,
    label: id,
    position: 0,
    values: values.map((name) => ({ name })),
  })

  it('offers the first row still awaiting values', () => {
    expect(autoExpandIndex([row('color', ['red']), row('size')], new Set())).toBe(1)
  })

  it('offers nothing once every row has values', () => {
    expect(autoExpandIndex([row('color', ['red'])], new Set())).toBe(-1)
  })

  // A type seeding two option types produces two empty rows. Declining the
  // second must not re-open the first.
  it('moves past a dismissed row to the next empty one', () => {
    const rows = [row('color'), row('size')]

    expect(autoExpandIndex(rows, new Set(['color']))).toBe(1)
    expect(autoExpandIndex(rows, new Set(['color', 'size']))).toBe(-1)
  })

  it('offers nothing when there are no rows', () => {
    expect(autoExpandIndex([], new Set())).toBe(-1)
  })
})

describe('reconcileVariants', () => {
  const colorVariant = (value: string, id: string) => ({
    ...blankVariant([{ name: 'color', value }], 0),
    id,
    prices: [{ currency: 'USD' as const, amount: '10.00' }],
  })
  const optionRow = (name: string, values: string[], position: number) => ({
    id: `ot_${name}`,
    name,
    label: name,
    position,
    values: values.map((value) => ({ name: value })),
  })
  const color = optionRow('color', ['red', 'blue'], 0)
  const size = optionRow('size', ['s', 'm'], 1)
  const condition = optionRow('condition', ['new', 'used'], 2)

  it('leaves variants that no longer match out of the saved list', () => {
    const existing = [colorVariant('red', 'variant_1'), colorVariant('blue', 'variant_2')]

    const { next, orphaned } = reconcileVariants(
      existing,
      generateVariantCombinations([color, size]),
    )

    expect(next).toHaveLength(4)
    expect(next.some((variant) => variant.id)).toBe(false)
    expect(orphaned.map((variant) => variant.id)).toEqual(['variant_1', 'variant_2'])
  })

  it('still lists the old variants after a further option is added', () => {
    const existing = [colorVariant('red', 'variant_1'), colorVariant('blue', 'variant_2')]
    const afterSize = reconcileVariants(existing, generateVariantCombinations([color, size]))

    const { next, orphaned } = reconcileVariants(
      [...afterSize.next, ...afterSize.orphaned],
      generateVariantCombinations([color, size, condition]),
    )

    expect(next).toHaveLength(8)
    expect(next.some((variant) => variant.id)).toBe(false)
    expect(orphaned.map((variant) => variant.id)).toEqual(['variant_1', 'variant_2'])
  })

  it('brings an old variant back when its options are selected again', () => {
    const existing = [colorVariant('red', 'variant_1'), colorVariant('blue', 'variant_2')]
    const afterSize = reconcileVariants(existing, generateVariantCombinations([color, size]))

    const { next, orphaned } = reconcileVariants(
      [...afterSize.next, ...afterSize.orphaned],
      generateVariantCombinations([color]),
    )

    expect(next.map((variant) => variant.id)).toEqual(['variant_1', 'variant_2'])
    expect(orphaned).toEqual([])
  })
})

describe('pendingOrphans', () => {
  const red = { ...blankVariant([{ name: 'color', value: 'red' }], 0), id: 'variant_1' }
  const blue = { ...blankVariant([{ name: 'color', value: 'blue' }], 1), id: 'variant_2' }
  const unsaved = { ...blankVariant([{ name: 'color', value: 'green' }], 2), sku: 'GREEN' }
  const sizes = [
    blankVariant(
      [
        { name: 'color', value: 'red' },
        { name: 'size', value: 's' },
      ],
      0,
    ),
  ]

  it('keeps them while the form does not hold them', () => {
    expect(pendingOrphans([red, blue, unsaved], sizes)).toEqual([red, blue, unsaved])
  })

  it('drops the ones a discard put back in the form', () => {
    expect(pendingOrphans([red, blue], [red, blue])).toEqual([])
  })
})

describe('stillPending', () => {
  const red = { ...blankVariant([{ name: 'color', value: 'red' }], 0), id: 'variant_1' }
  const blue = { ...blankVariant([{ name: 'color', value: 'blue' }], 1), id: 'variant_2' }
  const large = { ...blankVariant([{ name: 'size', value: 'large' }], 2), sku: 'LARGE' }

  it('settles the ones queued before the save was submitted', () => {
    const times = orphanTimes([red, blue], new Map(), 10)
    const withLarge = orphanTimes([red, blue, large], times, 30)
    expect(stillPending([red, blue, large], withLarge, { before: 20 })).toEqual([large])
  })

  it('keeps the time an orphan was first queued', () => {
    const times = orphanTimes([red], new Map(), 10)
    expect(orphanTimes([red, blue], times, 30).get('color=red')).toBe(10)
  })

  it('forgets a settled orphan, so the same variant queued during a later save stays', () => {
    const queued = orphanTimes([large], new Map(), 10)
    const discarded = settleOrphans([large], queued, { before: Number.POSITIVE_INFINITY })
    expect(discarded.orphans).toEqual([])
    expect(discarded.times.size).toBe(0)

    const requeued = orphanTimes([large], discarded.times, 30)
    expect(settleOrphans([large], requeued, { before: 20 }).orphans).toEqual([large])
  })

  it('gives a fresh time to a variant queued again after the form took it back', () => {
    const queued = orphanTimes([large], new Map(), 10)
    // A reset after a save put Large back in the form, so it is no longer pending.
    const requeued = orphanTimes([large], pendingTimes(queued, []), 30)
    expect(stillPending([large], requeued, { before: 20 })).toEqual([large])
  })

  it('settles all of them on a discard', () => {
    const times = orphanTimes([red, large], new Map(), 30)
    expect(stillPending([red, large], times, { before: Number.POSITIVE_INFINITY })).toEqual([])
  })
})
