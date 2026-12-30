import { SpreeError } from '@spree/admin-sdk'
import { describe, expect, it, vi } from 'vitest'
import { mapSpreeErrorsToForm } from '../src/lib/form-errors'
import { isSpreeError } from '../src/lib/spree-error'

/**
 * Stands in for another SDK's copy of the class. `@spree/sdk-core` is private
 * and bundled into each SDK, so `@spree/seller-sdk` throws an error of a class
 * that is shaped like this one but is not the same object — which is what the
 * seller panel hands this package. Written out rather than imported, since
 * this package depends on neither SDK at runtime.
 */
class ForeignSpreeError extends Error {
  readonly code = 'validation_error'
  readonly status = 422
  details?: Record<string, string[]>

  constructor(message: string) {
    super(message)
    this.name = 'SpreeError'
  }
}

const MESSAGE = 'Number does not look like a valid EU VAT registration'

describe('isSpreeError', () => {
  it('accepts an error from the SDK this package is built against', () => {
    const error = new SpreeError({ error: { code: 'validation_error', message: MESSAGE } }, 422)

    expect(isSpreeError(error)).toBe(true)
  })

  it('accepts an error from another SDK, which instanceof would reject', () => {
    const error = new ForeignSpreeError(MESSAGE)

    expect(error instanceof SpreeError).toBe(false)
    expect(isSpreeError(error)).toBe(true)
  })

  it('rejects anything else that was thrown', () => {
    expect(isSpreeError(new Error('network down'))).toBe(false)
    expect(isSpreeError(new TypeError('x is not a function'))).toBe(false)
    expect(isSpreeError({ name: 'SpreeError', code: 'validation_error', status: 422 })).toBe(false)
    expect(isSpreeError(undefined)).toBe(false)
  })
})

describe('mapSpreeErrorsToForm', () => {
  // What the seller panel hands it: the Seller API rejected an EU VAT number,
  // and the error came from an SDK this package was not built against.
  it('renders an error from another SDK onto the form', () => {
    const error = new ForeignSpreeError(MESSAGE)
    error.details = { value: ['does not look like a valid EU VAT registration'] }
    const setError = vi.fn()

    expect(mapSpreeErrorsToForm(error, setError)).toBe(true)
    expect(setError).toHaveBeenCalledWith('root', { type: 'server', message: MESSAGE })
    expect(setError).toHaveBeenCalledWith('value', {
      type: 'server',
      message: 'does not look like a valid EU VAT registration',
    })
  })
})
