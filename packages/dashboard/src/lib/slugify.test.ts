import { describe, expect, it } from 'vitest'
import { slugify } from './slugify'

describe('slugify', () => {
  it('joins words with hyphens and drops accents', () => {
    expect(slugify('  Été à la plage! ')).toBe('ete-a-la-plage')
  })

  it('spells out letters that carry no separate accent, as Rails does', () => {
    expect(slugify('Größe')).toBe('grosse')
    expect(slugify('Długość')).toBe('dlugosc')
    expect(slugify('Smørrebrød')).toBe('smorrebrod')
  })
})
