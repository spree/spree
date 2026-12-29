interface Translation {
  locale: string
}

/** Columns every translation has, which are not text to show. */
const NOT_TEXT = new Set(['id', 'locale', 'createdAt', 'updatedAt', 'deletedAt'])

/**
 * The record with its text in another language: `translated(product, 'pl')`. Text
 * without a translation stays in the store's default language, which is what the
 * record itself holds, so call it for the other languages only. A regional locale
 * such as `pt-BR` falls back to `pt` first. Load the record with `translations`.
 *
 * With `SPREE_ALWAYS_USE_TRANSLATIONS`, a product's default language is a translation
 * as well, so apply it first: `translated(translated(product, 'en'), 'pl')`.
 */
export function translated<Row extends { translations: Translation[] }>(
  row: Row,
  locale: string,
): Row {
  const [language] = locale.split('-')
  const result: Row = { ...row }

  for (const wanted of new Set([language, locale])) {
    const translation = row.translations.find((candidate) => candidate.locale === wanted) ?? {}
    for (const [field, text] of Object.entries(translation)) {
      const isText = field in row && !NOT_TEXT.has(field)
      if (isText && typeof text === 'string' && text.trim())
        Object.assign(result, { [field]: text })
    }
  }
  return result
}
