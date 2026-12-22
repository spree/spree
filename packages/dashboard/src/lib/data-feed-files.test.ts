import type { DataFeedFile } from '@spree/admin-sdk'
import { describe, expect, it } from 'vitest'
import { dataFeedFileState, dataFeedRun, isRunPending } from './data-feed-files'

function file(attributes: Partial<DataFeedFile>): DataFeedFile {
  return {
    id: 'dff_1',
    market_id: 'mkt_1',
    market_name: 'Europe',
    locale: 'de',
    storefront_url: null,
    item_count: 0,
    error_code: null,
    generated_at: null,
    updated_at: '2026-12-22T10:00:00Z',
    ...attributes,
  }
}

describe('dataFeedFileState', () => {
  it('reads the state from the last run', () => {
    expect(dataFeedFileState(file({ generated_at: '2026-12-22T10:00:00Z' }), null)).toBe('ready')
    expect(dataFeedFileState(file({}), null)).toBe('pending')
    // The last good file is still served, but the failure is what to act on.
    expect(
      dataFeedFileState(
        file({ generated_at: '2026-12-22T10:00:00Z', error_code: 'generation_failed' }),
        null,
      ),
    ).toBe('generation_failed')
  })

  it('is generating until the run asked for has written the file', () => {
    const before = file({ generated_at: '2026-12-22T10:00:00Z' })
    const run = dataFeedRun([before])
    const after = file({
      generated_at: '2026-12-22T10:05:00Z',
      updated_at: '2026-12-22T10:05:01Z',
    })

    expect(dataFeedFileState(before, run)).toBe('generating')
    expect(isRunPending([after, before], run)).toBe(true)
    expect(dataFeedFileState(after, run)).toBe('ready')
    expect(isRunPending([after], run)).toBe(false)
  })

  it('waits for the first files of a new feed', () => {
    const run = dataFeedRun([])

    expect(isRunPending([], run)).toBe(true)
    expect(isRunPending([file({ error_code: 'storefront_url_missing' })], run)).toBe(false)
  })
})
