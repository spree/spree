import { describe, expect, it } from 'vitest'
import { rejectedExamples } from '../../sdk-core/scripts/openapi-examples'
import * as schemas from '../src/zod'

// Parses the whole API reference, which a busy CI runner can take well over
// the default five seconds to do.
const TIMEOUT = 30_000

describe('generated Zod schemas', () => {
  it(
    'accept every response recorded in the Admin API reference',
    () => {
      const { checked, rejections } = rejectedExamples('admin', schemas)

      expect(checked).toBeGreaterThan(0)
      expect(rejections).toEqual([])
    },
    TIMEOUT,
  )

  it('rejects a value outside a closed enum and accepts any value of an open one', () => {
    const country = schemas.VariantSchema.shape.country_of_origin
    expect(country.safeParse('PL').success).toBe(true)
    expect(country.safeParse(null).success).toBe(true)
    expect(country.safeParse('XX').success).toBe(false)

    const captureMethod = schemas.StoreSchema.shape.capture_method
    expect(captureMethod.safeParse('manual').success).toBe(true)
    expect(captureMethod.safeParse('later').success).toBe(false)

    // Extensions may add claim statuses, so an unknown one still parses.
    expect(schemas.ClaimSchema.shape.status.safeParse('escalated').success).toBe(true)
  })
})
