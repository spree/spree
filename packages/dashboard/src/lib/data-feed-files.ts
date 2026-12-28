import type { DataFeed, DataFeedFile } from '@spree/admin-sdk'

export type DataFeedFileState =
  | 'ready'
  | 'generating'
  | 'pending'
  | 'generation_failed'
  | 'storefront_url_missing'

/** The status whose colour each state takes. */
export const DATA_FEED_FILE_STATUS: Record<DataFeedFileState, string> = {
  ready: 'available',
  generating: 'processing',
  pending: 'pending',
  generation_failed: 'failed',
  storefront_url_missing: 'failed',
}

/**
 * A run in progress. `after` is when the newest file was last written before
 * the run was asked for, or null when the feed had no files. `feedId` is the feed
 * the run was asked for on, where a page shows several.
 */
export interface DataFeedRun {
  after: string | null
  feedId?: string
}

/** Starts watching for a run that replaces the feed's current files. */
export function dataFeedRun(files: DataFeedFile[] = []): DataFeedRun {
  const times = files.map((file) => file.updated_at).sort()
  return { after: times.at(-1) ?? null }
}

function awaitsRun(file: DataFeedFile, run: DataFeedRun) {
  if (run.after && file.updated_at <= run.after) return true
  return !file.generated_at && !file.error_code
}

export function dataFeedFileState(file: DataFeedFile, run: DataFeedRun | null): DataFeedFileState {
  if (run && awaitsRun(file, run)) return 'generating'
  if (file.error_code) return file.error_code
  return file.generated_at ? 'ready' : 'pending'
}

/** Whether the run has files left to write. */
export function isRunPending(files: DataFeedFile[] = [], run: DataFeedRun) {
  return files.length === 0 || files.some((file) => awaitsRun(file, run))
}

/** The run as it bears on one feed of several: any other feed waits only for files never written. */
function runOf(feed: DataFeed, run: DataFeedRun): DataFeedRun {
  return run.feedId === feed.id ? run : { after: null }
}

/** Whether a feed, one of several on the page, has files left to write in the run. */
export function isFeedPending(feed: DataFeed, run: DataFeedRun) {
  return feed.active && isRunPending(feed.files, runOf(feed, run))
}

/** The state of a feed as a whole: a failed file first, then one not written yet. Null while it is off. */
export function dataFeedState(feed: DataFeed, run: DataFeedRun | null): DataFeedFileState | null {
  if (!feed.active) return null
  const states = (feed.files ?? []).map((file) => dataFeedFileState(file, run && runOf(feed, run)))
  const failure = states.find((state) => DATA_FEED_FILE_STATUS[state] === 'failed')
  if (failure) return failure
  if (states.length > 0 && states.every((state) => state === 'ready')) return 'ready'
  return run ? 'generating' : 'pending'
}
