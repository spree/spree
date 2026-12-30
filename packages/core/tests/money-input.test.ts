import { describe, expect, it } from 'vitest'
import { type CurrencyCode, currencyParts, isMoneyInput, normalizeMoneyInput } from '../src'

describe('normalizeMoneyInput', () => {
  it('passes through canonical en input', () => {
    expect(normalizeMoneyInput('19.99', 'en')).toBe('19.99')
    expect(normalizeMoneyInput('1,234.56', 'en')).toBe('1234.56')
    expect(normalizeMoneyInput('1234.56', 'en')).toBe('1234.56')
  })

  it('converts de comma-decimal + dot grouping to canonical', () => {
    expect(normalizeMoneyInput('19,99', 'de')).toBe('19.99')
    expect(normalizeMoneyInput('1.234,56', 'de')).toBe('1234.56')
    expect(normalizeMoneyInput('1.000.000,00', 'de')).toBe('1000000.00')
  })

  it('reads a lone group separator not followed by three digits as the decimal', () => {
    expect(normalizeMoneyInput('19.50', 'de')).toBe('19.50')
    expect(normalizeMoneyInput('0.5', 'de')).toBe('0.5')
    expect(normalizeMoneyInput('19.50 €', 'de')).toBe('19.50')
    expect(normalizeMoneyInput('19,50', 'en')).toBe('19.50')
    expect(normalizeMoneyInput('1.500 €', 'de')).toBe('1500')
    expect(normalizeMoneyInput('1.234.567', 'de')).toBe('1234567')
  })

  it('reads a lone comma as the decimal in a locale that groups with something else', () => {
    // de-CH groups with an apostrophe and has a period decimal.
    expect(normalizeMoneyInput('3,80', 'de-CH')).toBe('3.80')
    expect(normalizeMoneyInput('3,80 R$', 'de-CH')).toBe('3.80')
    expect(normalizeMoneyInput("1'234,5", 'de-CH')).toBe('1234.5')
    expect(normalizeMoneyInput('1,234', 'de-CH')).toBe('1234')
    expect(normalizeMoneyInput('3.80', 'de-CH')).toBe('3.80')
  })

  it('reads a lone comma as the decimal in a locale that writes its own marks', () => {
    // fa and ar-EG group with `٬` and use `٫` as the decimal.
    for (const locale of ['fa', 'ar-EG']) {
      expect(normalizeMoneyInput('19,99', locale)).toBe('19.99')
      expect(normalizeMoneyInput('0,5', locale)).toBe('0.5')
      expect(normalizeMoneyInput('1234,56', locale)).toBe('1234.56')
      expect(normalizeMoneyInput('-19,99 €', locale)).toBe('-19.99')
      expect(normalizeMoneyInput('19.99', locale)).toBe('19.99')
      expect(normalizeMoneyInput('1,234', locale)).toBe('1234')
      expect(normalizeMoneyInput('1,234,567', locale)).toBe('1234567')
      expect(normalizeMoneyInput('1,234.56', locale)).toBe('1234.56')
      expect(normalizeMoneyInput('1,234٫56', locale)).toBe('1234.56')
    }
  })

  it('reads digits typed in another script as the digits they stand for', () => {
    // Persian and some Arabic keyboards type their own digits, and Japanese
    // and Chinese input methods can type full-width ones.
    expect(normalizeMoneyInput('١٩٫٩٩', 'ar')).toBe('19.99')
    expect(normalizeMoneyInput('۱۹٫۹۹', 'fa')).toBe('19.99')
    expect(normalizeMoneyInput('١٬٢٣٤٫٥٦', 'ar-EG')).toBe('1234.56')
    expect(normalizeMoneyInput('१९.९९', 'hi')).toBe('19.99')
    expect(normalizeMoneyInput('１９．９９', 'ja')).toBe('19.99')
    expect(normalizeMoneyInput('１，２３４', 'ja')).toBe('1234')
    expect(normalizeMoneyInput('－５', 'ja')).toBe('-5')
    expect(normalizeMoneyInput('１２３', 'zh-CN')).toBe('123')
  })

  it('reads the Arabic decimal mark as the decimal in any locale', () => {
    expect(normalizeMoneyInput('19٫99', 'en')).toBe('19.99')
    expect(normalizeMoneyInput('1٫500', 'de')).toBe('1.500')
    expect(normalizeMoneyInput('1٬500', 'de')).toBe('1500')
  })

  it('handles fr narrow-space grouping', () => {
    // fr groups with U+202F (narrow no-break space) and uses a comma decimal.
    expect(normalizeMoneyInput('1 234,56', 'fr')).toBe('1234.56')
    expect(normalizeMoneyInput('73,45', 'fr')).toBe('73.45')
  })

  it('returns empty string for blank input', () => {
    expect(normalizeMoneyInput('', 'de')).toBe('')
    expect(normalizeMoneyInput('   ', 'de')).toBe('')
    expect(normalizeMoneyInput(null, 'de')).toBe('')
    expect(normalizeMoneyInput(undefined, 'de')).toBe('')
  })

  it('preserves a leading minus', () => {
    expect(normalizeMoneyInput('-5,00', 'de')).toBe('-5.00')
    expect(normalizeMoneyInput('-5.00', 'en')).toBe('-5.00')
  })

  it('drops stray currency symbols and whitespace', () => {
    expect(normalizeMoneyInput(' € 1.234,56 ', 'de')).toBe('1234.56')
    expect(normalizeMoneyInput('$19.99', 'en')).toBe('19.99')
  })

  it('keeps no-decimal values intact', () => {
    expect(normalizeMoneyInput('50', 'de')).toBe('50')
    expect(normalizeMoneyInput('1.000', 'de')).toBe('1000') // de: dot is grouping
    expect(normalizeMoneyInput('1,000', 'en')).toBe('1000') // en: comma is grouping
  })

  it('collapses stray separators to a single decimal point', () => {
    // Malformed multi-dot/interior-minus input must canonicalize, not pass through.
    expect(normalizeMoneyInput('1.2.3', 'en')).toBe('1.23')
    expect(normalizeMoneyInput('12-3.4', 'en')).toBe('123.4')
    expect(normalizeMoneyInput('-12-3.4', 'en')).toBe('-123.4')
  })

  it('returns empty for inputs with no digits', () => {
    expect(normalizeMoneyInput('.', 'en')).toBe('')
    expect(normalizeMoneyInput('-', 'en')).toBe('')
    expect(normalizeMoneyInput('abc', 'en')).toBe('')
  })
})

describe('isMoneyInput', () => {
  it('accepts amounts written in any locale, with or without a currency symbol', () => {
    expect(isMoneyInput('19.99', 'en')).toBe(true)
    expect(isMoneyInput('1,234.56', 'en')).toBe(true)
    expect(isMoneyInput('19,99', 'de')).toBe(true)
    expect(isMoneyInput('1.234,56 €', 'de')).toBe(true)
    expect(isMoneyInput('1\u202f234,56', 'fr')).toBe(true)
    expect(isMoneyInput('$19.99', 'en')).toBe(true)
    expect(isMoneyInput("1'234.50", 'de-CH')).toBe(true)
    expect(isMoneyInput('-5', 'en')).toBe(true)
    expect(isMoneyInput(' 0 ', 'en')).toBe(true)
  })

  it('reads a typed comma the same way in a locale that writes its own marks', () => {
    for (const locale of ['fa', 'ar-EG']) {
      expect(isMoneyInput('19,99', locale)).toBe(true)
      expect(isMoneyInput('0,5', locale)).toBe(true)
      expect(isMoneyInput('1,234', locale)).toBe(true)
      expect(isMoneyInput('1234,567', locale)).toBe(false)
      expect(isMoneyInput('1,234,56', locale)).toBe(false)
    }
  })

  it('accepts digits typed in another script', () => {
    expect(isMoneyInput('١٩٫٩٩', 'ar')).toBe(true)
    expect(isMoneyInput('۱۹٫۹۹', 'fa')).toBe(true)
    expect(isMoneyInput('１９．９９', 'ja')).toBe(true)
    expect(isMoneyInput('￥１，２３４', 'ja', 'JPY')).toBe(true)
    expect(isMoneyInput('١٬٢٣٬٤', 'ar-EG')).toBe(false)
    expect(isMoneyInput('１２ａｂｃ', 'ja')).toBe(false)
  })

  it('refuses text that normalizeMoneyInput would quietly blank or truncate', () => {
    expect(isMoneyInput('abc', 'en')).toBe(false)
    expect(isMoneyInput('12abc', 'en')).toBe(false)
    expect(isMoneyInput('1e3', 'en')).toBe(false)
    expect(isMoneyInput('N/A', 'en')).toBe(false)
    expect(isMoneyInput('€', 'de')).toBe(false)
    expect(isMoneyInput('.', 'en')).toBe(false)
    expect(isMoneyInput('-', 'en')).toBe(false)
    expect(isMoneyInput('5-', 'en')).toBe(false)
  })

  it('refuses malformed grouping that normalizeMoneyInput would collapse into another amount', () => {
    expect(isMoneyInput('1,234,56', 'en')).toBe(false)
    expect(isMoneyInput('1.2.3', 'en')).toBe(false)
    expect(isMoneyInput('5 5', 'en')).toBe(false)
    expect(isMoneyInput('1.234,56', 'en')).toBe(false)
    expect(isMoneyInput('1,234.56', 'de')).toBe(false)
    expect(isMoneyInput('1,00,000.50', 'en')).toBe(true)
    expect(isMoneyInput('19.50', 'de')).toBe(true)
    expect(isMoneyInput('.5', 'en')).toBe(true)
  })

  it('reads the currency’s code or a symbol written in letters when the currency is given', () => {
    expect(isMoneyInput('12,50 zł', 'pl', 'PLN')).toBe(true)
    expect(isMoneyInput('CHF 12.50', 'de-CH', 'CHF')).toBe(true)
    expect(isMoneyInput('12 usd', 'en', 'USD')).toBe(true)
    expect(isMoneyInput('12,50 zł', 'pl')).toBe(false)
    expect(isMoneyInput('12abc', 'en', 'USD')).toBe(false)
    expect(isMoneyInput('zł', 'pl', 'PLN')).toBe(false)
  })

  it('refuses a group that follows more than three digits', () => {
    expect(isMoneyInput('1234,567', 'en')).toBe(false)
    expect(isMoneyInput('1234.567', 'de')).toBe(false)
    expect(isMoneyInput('1,234', 'en')).toBe(true)
    expect(isMoneyInput('19,50', 'en')).toBe(true)
    expect(isMoneyInput('1234.567', 'en')).toBe(true)
    expect(isMoneyInput('1234,567', 'de')).toBe(true)
  })

  it('reads a comma decimal in de-CH as the amount it will be saved as', () => {
    expect(isMoneyInput('3,80', 'de-CH')).toBe(true)
    expect(normalizeMoneyInput('3,80', 'de-CH')).toBe('3.80')
    expect(isMoneyInput('3,80 R$', 'de-CH', 'BRL')).toBe(true)
    expect(normalizeMoneyInput('3,80 R$', 'de-CH')).toBe('3.80')
  })

  it('matches a whole marker before its last sign, at either end', () => {
    expect(isMoneyInput('R$ 12.50', 'en', 'BRL')).toBe(true)
    expect(isMoneyInput('12.50 R$', 'en', 'BRL')).toBe(true)
    expect(isMoneyInput('12,50 R$', 'pt-BR', 'BRL')).toBe(true)
    expect(isMoneyInput('12.50 R', 'en', 'BRL')).toBe(false)
    expect(isMoneyInput('12.50 R$ ', 'en', 'BRL')).toBe(true)
    expect(isMoneyInput('12.50 R$\u200f', 'en', 'BRL')).toBe(true)
    expect(isMoneyInput(' \u200e R$ 12.50', 'en', 'BRL')).toBe(true)
  })

  it('takes a currency marker once per end, not a run of them', () => {
    expect(isMoneyInput('USD USD 12', 'en', 'USD')).toBe(false)
    expect(isMoneyInput('12 USD USD ', 'en', 'USD')).toBe(false)
  })

  it('reads a long pasted value in linear time', () => {
    const started = Date.now()
    expect(isMoneyInput(`${'1 '.repeat(50_000)}x`, 'en')).toBe(false)
    expect(isMoneyInput(`${'USD'.repeat(50_000)}1`, 'en', 'USD')).toBe(false)
    expect(isMoneyInput(`1${'USD'.repeat(50_000)}`, 'en', 'USD')).toBe(false)
    expect(Date.now() - started).toBeLessThan(1000)
  })

  it('does not count a blank field as an amount', () => {
    expect(isMoneyInput('', 'en')).toBe(false)
    expect(isMoneyInput('   ', 'en')).toBe(false)
    expect(isMoneyInput(null, 'en')).toBe(false)
    expect(isMoneyInput(undefined, 'en')).toBe(false)
  })
})

describe('currencyParts', () => {
  it('gives a currency’s symbol and decimal separator in a locale', () => {
    expect(currencyParts('EUR', 'de')).toEqual({ symbol: '€', decimal: ',' })
    expect(currencyParts('USD', 'en')).toEqual({ symbol: '$', decimal: '.' })
  })

  it('falls back to the code and a period for an unknown currency', () => {
    expect(currencyParts('XYZ1' as CurrencyCode, 'en')).toEqual({ symbol: 'XYZ1', decimal: '.' })
  })
})
