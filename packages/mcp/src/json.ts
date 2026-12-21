/** A JSON object as the Store API or an agent sent it: nothing about its shape is trusted. */
export type Json = Record<string, unknown>

export function isObject(value: unknown): value is Json {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

/** The object without its `undefined` and `null` entries. */
export function compact<T extends Json>(object: T): T {
  return Object.fromEntries(Object.entries(object).filter(([, value]) => value != null)) as T
}
