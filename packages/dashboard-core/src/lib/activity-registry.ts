import type { Activity } from '@spree/admin-sdk'
import type { ComponentType } from 'react'
import { useSyncExternalStore } from 'react'

/**
 * How a timeline shows each kind of entry. Mirrors `search-registry.ts`: a
 * module singleton the dashboard fills at boot (`@/timeline/register`), read
 * reactively by the timeline.
 *
 * A kind is the event that recorded the entry (`payment.completed`) or
 * `comment`. A plugin that registers its own kind on the server shows it by
 * registering a renderer here; a kind with no renderer still gets a plain
 * entry naming the kind. One event can put an entry on several timelines —
 * an order placed is on the order's and the customer's — so a renderer can
 * be limited to one `subjectType`, which wins over one that is not.
 */
export interface ActivityProps<Subject = unknown> {
  activity: Activity
  /** The record whose timeline it is, such as an order, for its currency and records. */
  subject: Subject
}

export interface ActivityKind<Subject = any> {
  kind: string
  /** Only for entries on this kind of record's timeline (`order`, `customer`); every timeline without it. */
  subjectType?: string
  /** A small mark before the sentence, for entries worth telling apart, such as an app's. */
  icon?: ComponentType<{ className?: string }>
  /** One sentence saying what happened, or the whole card when `card` is set. */
  Summary: ComponentType<ActivityProps<Subject>>
  /** Shown as a card across the rail, as a comment is, rather than as a line on it. */
  card?: boolean
  /** The Summary already names who did it, so the actor is not added after it. */
  namesActor?: boolean
  /** More to show under the sentence, behind a toggle, when the entry has it. */
  Details?: ComponentType<ActivityProps<Subject>>
  /** Whether this entry has anything for `Details` to show; without it, every entry does. */
  hasDetails?: (activity: Activity) => boolean
}

interface ActivityMutator {
  /** Register a kind, replacing any renderer it had, so a plugin can restyle a built-in. */
  register(kind: ActivityKind): void
  /** Remove a kind, or its renderer for one subject type. No-op when missing. */
  remove(kind: string, subjectType?: string): void
}

function keyFor(kind: string, subjectType?: string): string {
  return subjectType ? `${subjectType}:${kind}` : kind
}

const kinds = new Map<string, ActivityKind>()
const listeners = new Set<() => void>()
let snapshot: ReadonlyMap<string, ActivityKind> = new Map()

function notify() {
  snapshot = new Map(kinds)
  for (const listener of listeners) listener()
}

export const activityRegistry: ActivityMutator = {
  register(kind) {
    kinds.set(keyFor(kind.kind, kind.subjectType), kind)
    notify()
  },
  remove(kind, subjectType) {
    if (kinds.delete(keyFor(kind, subjectType))) notify()
  },
}

function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}

function getSnapshot(): ReadonlyMap<string, ActivityKind> {
  return snapshot
}

/** The renderer for an entry: the one for its subject type, else the one for every timeline. */
export function findActivityKind(
  kinds: ReadonlyMap<string, ActivityKind>,
  activity: Pick<Activity, 'kind' | 'subject_type'>,
): ActivityKind | undefined {
  return kinds.get(keyFor(activity.kind, activity.subject_type)) ?? kinds.get(activity.kind)
}

/** Reactively read the registered kinds; look one up with `findActivityKind`. */
export function useActivityKinds(): ReadonlyMap<string, ActivityKind> {
  return useSyncExternalStore(subscribe, getSnapshot, getSnapshot)
}

/** Test-only: clear the registry. */
export function __resetActivityRegistry(): void {
  kinds.clear()
  notify()
}
