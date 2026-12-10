import { type CurrencyCode, isMoneyInput, normalizeMoneyInput } from '@spree/core'

// How a committed cell of the Edit prices sheet is read. The bulk endpoint
// reads a blank amount as "delete this price", so only a cell the merchant
// actually cleared may come back blank: anything else that is not a price is
// refused, and the cell keeps the value it had (V-3901).

export type CellRead<T> = { ok: true; value: T } | { ok: false; input: string }

/**
 * Reads a Price or Compare-at cell. A cleared cell is `null`; an amount comes
 * back canonical (`"1234.56"`); text that is not an amount (`"abc"`) is refused
 * rather than read as blank. The currency lets its code or lettered symbol
 * (`12,50 zł`) stand beside the amount.
 */
export function readAmountCell(
  raw: string | null,
  locale: string,
  currency?: CurrencyCode,
): CellRead<string | null> {
  const input = raw?.trim() ?? ''
  if (input === '') return { ok: true, value: null }
  if (!isMoneyInput(input, locale, currency)) return { ok: false, input }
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
  // Leading zeros go as text: `Number()` would print a long quantity as
  // `1e+21` and round anything past 2^53.
  const value = input.replace(/^0+(?=\d)/, '')
  if (!/^\d+$/.test(input) || (value.length === 1 && Number(value) < 2)) {
    return { ok: false, input }
  }
  return { ok: true, value }
}
