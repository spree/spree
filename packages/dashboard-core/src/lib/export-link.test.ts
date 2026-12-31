import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { pendingExportTenant, rememberPendingExport, takePendingExport } from './export-link'

describe('an export link kept during sign-in', () => {
  beforeEach(() => {
    const stored = new Map<string, string>()
    vi.stubGlobal('window', {
      sessionStorage: {
        getItem: (key: string) => stored.get(key) ?? null,
        setItem: (key: string, value: string) => stored.set(key, value),
        removeItem: (key: string) => stored.delete(key),
      },
    })
  })
  afterEach(() => vi.unstubAllGlobals())

  it('is used once, past a return to the landing page', () => {
    rememberPendingExport('/store_1/products', { export: 'exp_1' })
    rememberPendingExport('/', {})
    expect(takePendingExport('store_1')).toBe('exp_1')
    expect(takePendingExport('store_1')).toBeUndefined()
  })

  it('waits for the seller it belongs to', () => {
    rememberPendingExport('/sel_1', { export: 'exp_1' })
    expect(takePendingExport('sel_2')).toBeUndefined()
    expect(pendingExportTenant()).toBe('sel_1')
    expect(takePendingExport('sel_1')).toBe('exp_1')
  })

  it('is dropped when another page is opened while signed out', () => {
    rememberPendingExport('/store_1', { export: 'exp_1' })
    rememberPendingExport('/store_1/orders', {})
    expect(takePendingExport('store_1')).toBeUndefined()
  })

  it('ignores a value that is not an export id', () => {
    rememberPendingExport('/store_1', { export: '../orders/or_1' })
    expect(takePendingExport('store_1')).toBeUndefined()
  })
})
