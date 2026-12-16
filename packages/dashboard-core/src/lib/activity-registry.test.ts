import { describe, expect, it } from 'vitest'
import { type ActivityKind, findActivityKind } from './activity-registry'

const Summary = () => null

describe('findActivityKind', () => {
  const forEvery: ActivityKind = { kind: 'order.placed', Summary }
  const forCustomers: ActivityKind = { kind: 'order.placed', subjectType: 'customer', Summary }
  // Keyed as the registry keys them: `<subjectType>:<kind>`, or the kind alone.
  const kinds = new Map([
    ['order.placed', forEvery],
    ['customer:order.placed', forCustomers],
  ])

  it('prefers the renderer for the entry’s subject type', () => {
    expect(findActivityKind(kinds, { kind: 'order.placed', subject_type: 'customer' })).toBe(
      forCustomers,
    )
  })

  it('falls back to the renderer for every timeline', () => {
    expect(findActivityKind(kinds, { kind: 'order.placed', subject_type: 'order' })).toBe(forEvery)
  })

  it('finds nothing for a kind with no renderer', () => {
    expect(
      findActivityKind(kinds, { kind: 'loyalty.points_awarded', subject_type: 'order' }),
    ).toBeUndefined()
  })
})
