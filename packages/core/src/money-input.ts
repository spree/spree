// Reading amounts people type. Spree accepts amounts only as canonical decimal
// strings ("1234.56": a period decimal, no grouping), and never parses a
// comma or a period on the server, because how a number is written is a
// presentation concern. A client converts what was typed in the reader's own
// format, in the same locale the field is displayed in, so a value reads back
// exactly as it was shown.

import type { CurrencyCode } from './code-lists.generated'

/**
 * Derives a locale's decimal and group separators via `Intl`. `fr` groups with
 * a narrow no-break space (U+202F), so we read the real characters rather than
 * assuming `,`/`.`/`" "`.
 */
function separatorsFor(locale: string): { decimal: string; group: string } {
  try {
    const parts = new Intl.NumberFormat(locale, { useGrouping: true }).formatToParts(11111.1)
    return {
      decimal: parts.find((p) => p.type === 'decimal')?.value ?? '.',
      group: parts.find((p) => p.type === 'group')?.value ?? '',
    }
  } catch {
    return { decimal: '.', group: '' }
  }
}

/**
 * The marks a locale reads ASCII input with: its own, or `.` and `,` in a
 * locale that writes its own (`fa`: `٫` and `٬`), which takes ASCII input the
 * `en` way.
 */
function asciiSeparatorsFor(locale: string): { decimal: string; group: string } {
  const formats = separatorsFor(locale)
  const native = formats.decimal === '.' || formats.decimal === ','
  return native ? formats : { decimal: '.', group: ',' }
}

const DECIMAL_DIGIT = /\p{Nd}/u
// Each non-ASCII digit's zero, found once per digit.
const digitZeros = new Map<number, number>()

// Unicode assigns decimal digits in runs of ten, from 0 to 9, so a digit's
// value is its distance from the start of its run, modulo ten.
function digitValue(code: number): number {
  let zero = digitZeros.get(code)
  if (zero === undefined) {
    zero = code
    while (DECIMAL_DIGIT.test(String.fromCodePoint(zero - 1))) zero--
    digitZeros.set(code, zero)
  }
  return (code - zero) % 10
}

// Digits from other scripts (Arabic-Indic `١٢`, Persian `۱۲`, Devanagari
// `१२`) and the full-width forms Japanese and Chinese input methods can type
// (`１２．５`) read as the ASCII they stand for, and the Arabic decimal and
// group marks `٫` and `٬` as the locale's. Dropped as stray characters
// instead, `١٩` would read as blank and `19٫99` as 1999.
function toAscii(value: string, locale: string): string {
  // Most input is plain ASCII, with nothing to replace.
  if (!/[\u0080-\uffff]/.test(value)) return value
  let marks: { decimal: string; group: string } | undefined
  return value.replace(/[\u066b\u066c\uff01-\uff5e]|(?![0-9])\p{Nd}/gu, (char) => {
    if (char === '\u066b' || char === '\u066c') {
      marks ??= asciiSeparatorsFor(locale)
      return char === '\u066b' ? marks.decimal : marks.group
    }
    const code = char.codePointAt(0) as number
    if (code >= 0xff01 && code <= 0xff5e) return String.fromCharCode(code - 0xfee0)
    return String(digitValue(code))
  })
}

/**
 * Converts a locale-formatted amount string to a canonical decimal string.
 *
 * - `"1.234,56"` under `de` → `"1234.56"`
 * - `"1 234,56"` under `fr` → `"1234.56"` (narrow-space grouping)
 * - `"19.99"` under `en` → `"19.99"`
 * - `"19.50"` under `de` → `"19.50"` (a period can't be grouping before two digits)
 * - `"١٩٫٩٩"` under `ar`, `"１９．９９"` under `ja` → `"19.99"` (other scripts' digits)
 * - `""` / whitespace → `""`
 *
 * Strips the locale's group separator and any whitespace, standardizes the
 * decimal separator to `.`, and drops stray characters. Keeps the value as a
 * string throughout — never `Number()`-coerces — to preserve precision.
 *
 * @param raw the merchant's typed value
 * @param locale the display locale the value was entered in (e.g. `de`)
 * @returns canonical `"1234.56"`-form string, or `''` for blank input
 */
export function normalizeMoneyInput(raw: string | null | undefined, locale: string): string {
  if (raw == null) return ''
  const trimmed = toAscii(raw, locale).trim()
  if (trimmed === '') return ''

  const { decimal, group } = separatorsFor(locale)

  let out = trimmed
  // A group separator is always followed by exactly three digits, so a lone
  // one that is not (`19.50` under `de`) is the merchant typing the other
  // decimal mark. `1.500` stays ambiguous and is read the locale's way.
  const groupParts = group.trim() === '' ? [] : out.split(group)
  if (
    groupParts.length === 2 &&
    !out.includes(decimal) &&
    (groupParts[1].match(/^\d*/)?.[0].length ?? 0) !== 3
  ) {
    out = groupParts.join(decimal)
  }
  // A comma in a locale that neither groups nor decimals with it (`de-CH`:
  // `'` and `.`, `fa`: `٬` and `٫`) is the other common mark, read by the same
  // rule. Dropped as a stray character instead, `3,80` would read as 380.
  if (decimal !== ',' && group !== ',' && !out.includes('.') && !out.includes(decimal)) {
    const commaParts = out.split(',')
    if (commaParts.length === 2 && commaParts[1].replace(/\D/g, '').length !== 3) {
      out = commaParts.join('.')
    }
  }
  // Remove the locale's grouping separator (explicit char) plus any whitespace
  // (covers narrow/no-break spaces used by some locales as the group char).
  if (group) out = out.split(group).join('')
  out = out.replace(/\s/g, '')
  // Standardize the decimal separator to `.`.
  if (decimal !== '.') out = out.split(decimal).join('.')
  // Drop anything that isn't a digit, dot, or minus.
  out = out.replace(/[^0-9.-]/g, '')

  // Enforce the canonical shape: a single optional leading minus, then digits
  // with at most one decimal point. Stray separators (`1.2.3`) or interior
  // minus signs (`12-3.4`) would otherwise reach the API as malformed values.
  const negative = out.startsWith('-')
  const digitsAndDots = out.replace(/-/g, '')
  const firstDot = digitsAndDots.indexOf('.')
  const canonical =
    firstDot === -1
      ? digitsAndDots
      : `${digitsAndDots.slice(0, firstDot)}.${digitsAndDots.slice(firstDot + 1).replace(/\./g, '')}`

  if (canonical === '' || canonical === '.') return ''
  return negative ? `-${canonical}` : canonical
}

// What may sit around an amount: whitespace, currency signs (`$`, `€`, `₫`)
// and the bidirectional marks `Intl` wraps Arabic amounts in.
const AFFIX_CHAR = /[\p{Sc}\s\u200e\u200f\u061c]/u
// The part of that which is never a currency sign: dropped before a whole
// marker is matched, so a trailing space does not hide the `R$` before it.
const SPACE_CHAR = /[\s\u200e\u200f\u061c]/u
// What an amount itself is written with: digits and the separators any locale
// uses (period, comma, apostrophe, spaces).
const NUMBER_BODY = /^[\d.,'\u2019\s]+$/
const SEPARATOR = /([.,'\u2019]|\s)/

/** A separator's kind: every space reads the same, and so do both apostrophes. */
function separatorClass(sep: string): string {
  if (/\s/.test(sep)) return ' '
  if (sep === '\u2019') return "'"
  return sep
}

/**
 * The ways a currency is written next to an amount in a locale: its code
 * (`PLN`), its symbol (`zł`, `CHF`, `R$`) and its narrow symbol (`kr`).
 * Longest first, so `CA$` is stripped before `$`.
 */
function currencyMarkers(currency: CurrencyCode, locale: string): string[] {
  const out = new Set<string>([currency])
  for (const currencyDisplay of ['symbol', 'narrowSymbol'] as const) {
    try {
      const value = new Intl.NumberFormat(locale, { style: 'currency', currency, currencyDisplay })
        .formatToParts(1)
        .find((p) => p.type === 'currency')?.value
      if (value) out.add(value)
    } catch {
      // An unknown currency or locale still has its code.
    }
  }
  return [...out].sort((a, b) => b.length - a.length)
}

// Index loops rather than an anchored regex: `[…]+$` backtracks quadratically
// on a long pasted value. At each end a whole currency marker is matched
// before single signs are dropped, so the `$` of a trailing `R$` is not taken
// on its own and leave a stray `R`. A marker is taken at most once per end,
// and each comparison is bounded by the marker's length, so the scan stays
// linear however many markers a pasted value repeats.
function stripAffixes(value: string, markers: string[]): string {
  const lowered = markers.map((m) => m.toLowerCase())
  let start = 0
  let end = value.length
  let markerAtStart = false
  let markerAtEnd = false
  for (;;) {
    const before = end - start
    while (start < end && SPACE_CHAR.test(value[start])) start++
    while (end > start && SPACE_CHAR.test(value[end - 1])) end--
    if (!markerAtStart) {
      const m = lowered.find(
        (marker) =>
          marker.length <= end - start &&
          value.slice(start, start + marker.length).toLowerCase() === marker,
      )
      if (m) {
        start += m.length
        markerAtStart = true
      }
    }
    while (start < end && AFFIX_CHAR.test(value[start])) start++
    if (!markerAtEnd) {
      const m = lowered.find(
        (marker) =>
          marker.length <= end - start &&
          value.slice(end - marker.length, end).toLowerCase() === marker,
      )
      if (m) {
        end -= m.length
        markerAtEnd = true
      }
    }
    while (end > start && AFFIX_CHAR.test(value[end - 1])) end--
    if (end - start === before) return value.slice(start, end)
  }
}

/**
 * Whether the digits and separators form one number that the locale's reading
 * in `normalizeMoneyInput` keeps intact. Grouping must be regular
 * (`1,234,567`, or the Indian `1,00,000`), and a decimal mark after grouping
 * must be the locale's own, so a typo like `1,234,56` or `1.2.3` is refused
 * rather than collapsed into `123456` or `1.23`.
 */
function isWellFormedNumber(body: string, locale: string): boolean {
  const parts = body.split(SEPARATOR)
  const digits = parts.filter((_, i) => i % 2 === 0)
  const seps = parts.filter((_, i) => i % 2 === 1).map(separatorClass)
  if (seps.length === 0) return true

  const { decimal, group: groupMark } = asciiSeparatorsFor(locale)
  const group = separatorClass(groupMark)
  // Spaces and apostrophes are always dropped, so they group in any locale.
  const canGroup = (cls: string) => cls !== decimal && (cls === group || cls === ' ' || cls === "'")

  const last = seps[seps.length - 1]
  if (seps.length === 1) {
    // `.5`: a bare decimal.
    if (digits[0] === '') return (last === '.' || last === ',') && digits[1] !== ''
    if (digits[1] === '') return false
    // A lone period or comma is either mark, and normalizeMoneyInput tells
    // them apart: three digits after anything but the locale's decimal are a
    // group, which may follow at most three digits (`1234,567` is a typo, not
    // 1234567). A space or apostrophe can only group.
    if (last === '.' || last === ',') {
      return last === decimal || digits[1].length !== 3 || digits[0].length <= 3
    }
    return digits[0].length <= 3 && digits[1].length === 3
  }

  if (digits.some((d) => d === '') || digits[0].length > 3) return false
  // All one kind is grouping alone. Otherwise the last is the decimal mark.
  const allSame = seps.every((s) => s === last)
  if (!allSame && last !== decimal) return false
  const groupSeps = allSame ? seps : seps.slice(0, -1)
  const groups = allSame ? digits.slice(1) : digits.slice(1, -1)
  if (!groupSeps.every((s) => s === groupSeps[0]) || !canGroup(groupSeps[0])) return false
  return groups.every((d, i) =>
    i === groups.length - 1 ? d.length === 3 : d.length === 2 || d.length === 3,
  )
}

/**
 * Whether what was typed reads as an amount at all, before it is normalized.
 *
 * `normalizeMoneyInput` drops characters it does not recognize, so `"abc"`
 * comes back as `""` — the same answer as a cleared field — and it collapses
 * stray separators, so `"1,234,56"` comes back as `"123456"`. A client that
 * treats a blank amount as "remove this price" must ask this first, or a typo
 * deletes or rewrites a price.
 *
 * - `"19,99"`, `"1.234,56 €"`, `"$19.99"`, `"-5"`, `"١٩٫٩٩"` → `true`
 * - `"12,50 zł"`, `"CHF 12.50"` → `true` when `currency` is given
 * - `"abc"`, `"12abc"`, `"1e3"`, `"€"`, `"1,234,56"`, `"1.2.3"` → `false`
 * - `""` / whitespace → `false` (blank is not an amount; check for it first)
 *
 * @param raw the merchant's typed value
 * @param locale the display locale the value was entered in (e.g. `de`)
 * @param currency the amount's currency, so that its code or a symbol written
 *   in letters (`zł`, `kr`, `CHF`) reads as a symbol rather than as text
 */
export function isMoneyInput(
  raw: string | null | undefined,
  locale: string,
  currency?: CurrencyCode,
): boolean {
  if (raw == null) return false
  const markers = currency ? currencyMarkers(currency, locale) : []
  let body = stripAffixes(toAscii(raw, locale), markers)
  let sign = ''
  if (body.startsWith('-') || body.startsWith('+')) {
    sign = body.startsWith('-') ? '-' : ''
    body = stripAffixes(body.slice(1), markers)
  }
  if (!NUMBER_BODY.test(body) || !/\d/.test(body)) return false
  if (!isWellFormedNumber(body, locale)) return false
  // Callers normalize what was typed, symbol and all, so the symbol must not
  // change the reading: the period in `Fr. 12` would otherwise make it `.12`.
  const canonical = normalizeMoneyInput(`${sign}${body}`, locale)
  return canonical !== '' && normalizeMoneyInput(raw, locale) === canonical
}

/**
 * A currency's symbol and decimal separator in a locale, for labelling an
 * amount input ("€" and "," for EUR in `de`). An unknown currency falls back
 * to its code and a period.
 */
export function currencyParts(
  currencyCode: CurrencyCode,
  locale: string,
): { symbol: string; decimal: string } {
  try {
    const parts = new Intl.NumberFormat(locale, {
      style: 'currency',
      currency: currencyCode,
    }).formatToParts(1234.56)
    return {
      symbol: parts.find((p) => p.type === 'currency')?.value ?? currencyCode,
      decimal: parts.find((p) => p.type === 'decimal')?.value ?? '.',
    }
  } catch {
    return { symbol: currencyCode, decimal: '.' }
  }
}
