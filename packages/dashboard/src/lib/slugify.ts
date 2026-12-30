/** Letters Unicode does not split into a base letter and a mark, as Rails spells them. */
const TRANSLITERATIONS: Record<string, string> = {
  ß: 'ss',
  æ: 'ae',
  œ: 'oe',
  ø: 'o',
  ł: 'l',
  đ: 'd',
  ð: 'd',
  þ: 'th',
  ħ: 'h',
  ı: 'i',
  ŋ: 'ng',
  ŧ: 't',
}

/**
 * Mirrors ActiveSupport's `String#parameterize`: lowercase, ASCII-friendly,
 * hyphen-separated. Keeps a code preview in step with what `normalizes :code`
 * produces on the model, so an operator sees the final slug as they type.
 */
export function slugify(value: string): string {
  return value
    .normalize('NFKD')
    .replace(/\p{M}/gu, '')
    .toLowerCase()
    .replace(/[ßæœøłđðþħıŋŧ]/g, (letter) => TRANSLITERATIONS[letter])
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
}
