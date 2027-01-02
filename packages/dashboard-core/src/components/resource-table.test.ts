import type { ComponentProps } from 'react'
import { describe, expect, it } from 'vitest'
import type { ResourceTable } from './resource-table'

// Type-only, so the suite's `environment: 'node'` never has to load a
// component built for the browser. `tsc --noEmit` covers `src/**`, which is
// what gives the assertions below their teeth: each one fails the typecheck
// if the prop is renamed, dropped or retyped, even though the runtime
// expectations would still pass.
type Props = ComponentProps<typeof ResourceTable>

describe('the staleTime prop', () => {
  it('is accepted, as a number of milliseconds', () => {
    const props = { staleTime: 30_000 } satisfies Pick<Props, 'staleTime'>

    expect(props.staleTime).toBe(30_000)
  })

  // The default matters as much as the prop: every table that does not ask
  // for it must keep revalidating on mount and focus.
  it('is optional', () => {
    const props = {} satisfies Pick<Props, 'staleTime'>

    expect(props).not.toHaveProperty('staleTime')
  })

  it('is a duration rather than a flag', () => {
    // @ts-expect-error - `true` is not a number of milliseconds
    const props = { staleTime: true } satisfies Pick<Props, 'staleTime'>

    expect(props.staleTime).toBe(true)
  })
})
