import type { DataFeed, DataFeedFile } from '@spree/admin-sdk'
import { describe, expect, it } from 'vitest'
import {
  dataFeedFileState,
  dataFeedRun,
  dataFeedState,
  isFeedPending,
  isRunPending,
} from './data-feed-files'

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

describe('dataFeedState', () => {
  const feed = (files: DataFeedFile[], active = true) =>
    ({ id: 'df_1', active, files }) as unknown as DataFeed
  const written = { generated_at: '2026-12-22T10:00:00.000Z', error_code: null } as DataFeedFile
  const unwritten = { generated_at: null, error_code: null } as DataFeedFile
  const failed = { generated_at: null, error_code: 'generation_failed' } as DataFeedFile

  const run = dataFeedRun([])

  it('names what needs attention first', () => {
    expect(dataFeedState(feed([written, unwritten, failed]), run)).toBe('generation_failed')
    expect(dataFeedState(feed([written, unwritten]), run)).toBe('generating')
    expect(dataFeedState(feed([written]), run)).toBe('ready')
  })

  it('stops saying a feed is generating once its run is given up on', () => {
    expect(dataFeedState(feed([]), null)).toBe('pending')
    expect(dataFeedState(feed([written, unwritten]), null)).toBe('pending')
    expect(dataFeedState(feed([written]), null)).toBe('ready')
  })

  it('waits for the first files, unless the feed is off', () => {
    expect(dataFeedState(feed([]), run)).toBe('generating')
    expect(dataFeedState(feed([], false), run)).toBeNull()
  })

  it('waits for a feed turned back on before its old files were deleted, and for no other feed', () => {
    const old = file({ generated_at: '2026-12-22T10:00:00Z' })
    const restarted = feed([old])
    const other = { ...feed([old]), id: 'df_2' }
    const run = { ...dataFeedRun([old]), feedId: 'df_1' }

    expect(isFeedPending(restarted, run)).toBe(true)
    expect(dataFeedState(restarted, run)).toBe('generating')
    expect(isFeedPending(other, run)).toBe(false)
    expect(dataFeedState(other, run)).toBe('ready')
  })

  it('shows a failure of the run at once, but not one the run has yet to replace', () => {
    const old = file({ error_code: 'generation_failed' })
    const fresh = file({ error_code: 'generation_failed', updated_at: '2026-12-22T10:05:00Z' })
    const run = { ...dataFeedRun([old]), feedId: 'df_1' }

    expect(dataFeedState(feed([old, old]), run)).toBe('generating')
    expect(dataFeedState(feed([old, fresh]), run)).toBe('generation_failed')
  })
})
