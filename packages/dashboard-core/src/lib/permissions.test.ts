import { describe, expect, it } from 'vitest'
import { holdsPermission } from './permissions'

describe('holdsPermission', () => {
  it('answers from the keys a role holds', () => {
    expect(holdsPermission(['write_orders', 'write_gift_cards'], 'write_gift_cards', false)).toBe(
      true,
    )
    expect(holdsPermission(['write_orders'], 'write_gift_cards', true)).toBe(false)
  })

  it('leaves a custom ability, which holds no keys, to its own rules', () => {
    expect(holdsPermission([], 'write_gift_cards', true)).toBe(true)
    expect(holdsPermission([], 'write_gift_cards', false)).toBe(false)
  })
})
