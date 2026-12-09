import { isMoneyInput, normalizeMoneyInput } from '@spree/core'

// How a committed cell of the Edit prices sheet is read. The bulk endpoint
// reads a blank amount as "delete this price", so only a cell the merchant
// actually cleared may come back blank: anything else that is not a price is
// refused, and the cell keeps the value it had (V-3901).

export type CellRead<T> = { ok: true; value: T } | { ok: false; input: string }

/**
 * Reads a Price or Compare-at cell. A cleared cell is `null`; an amount comes
 * back canonical (`"1234.56"`); text that is not an amount (`"abc"`) is refused
 * rather than read as blank.
 */
export function readAmountCell(raw: string | null, locale: string): CellRead<string | null> {
  const input = raw?.trim() ?? ''
  if (input === '') return { ok: true, value: null }
  if (!isMoneyInput(input, locale)) return { ok: false, input }
  return { ok: true, value: normalizeMoneyInput(input, locale) }
}

/**
 * Reads a quantity break's quantity cell. A cleared cell is `''`; a quantity
 * is a whole number of 2 or more, since 1 is the variant's own price. Anything
 * else is refused: an unreadable quantity goes out as `null`, which the bulk
 * endpoint reads as the bottom rung and would overwrite the variant's price.
 */
export function readQuantityCell(raw: string | null): CellRead<string> {
  const input = raw?.trim() ?? ''
  if (input === '') return { ok: true, value: '' }
  if (!/^\d+$/.test(input) || Number(input) < 2) return { ok: false, input }
  return { ok: true, value: String(Number(input)) }
}
