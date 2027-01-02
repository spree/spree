import type { SpreeError } from '@spree/admin-sdk'

/**
 * Whether a thrown value is an API error, recognised by shape rather than by
 * `instanceof`.
 *
 * `@spree/sdk-core` is private, so each SDK bundles its own copy of it
 * (`noExternal` in their tsup configs) and each therefore carries its own
 * `SpreeError` class. This package is shared by the admin dashboard, which
 * throws `@spree/admin-sdk` errors, and the seller panel, which throws
 * `@spree/seller-sdk` ones — so a check written against either class is false
 * for the other, and the panel that was not the one tested silently shows no
 * validation messages at all.
 *
 * The name is set in the constructor and survives bundling, which `instanceof`
 * does not.
 */
export function isSpreeError(error: unknown): error is SpreeError {
  if (!(error instanceof Error) || error.name !== 'SpreeError') return false

  const { code, status } = error as SpreeError
  return typeof code === 'string' && typeof status === 'number'
}
