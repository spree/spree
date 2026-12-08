import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { describe, expect, it } from 'vitest'
import { renderMethodDocs } from '../../sdk-core/scripts/method-docs'

// Parses the whole API reference, which a busy CI runner can take well over
// the default five seconds to do.
const TIMEOUT = 30_000

describe('Seller SDK method docs', () => {
  it(
    'match the examples and the API reference',
    () => {
      const result = renderMethodDocs(
        'seller',
        path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..'),
      )

      expect(result.unmatchedExamples).toEqual([])
      expect(
        result.generated === result.current,
        `${result.file} is out of date. Run \`pnpm docs:examples\` and commit the result.`,
      ).toBe(true)
    },
    TIMEOUT,
  )
})
