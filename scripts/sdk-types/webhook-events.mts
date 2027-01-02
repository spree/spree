// The typed event map `@spree/sdk/webhooks` exports, and the Zod schema of each
// event's `data`.

export interface WebhookEvent {
  name: string
  // The Store SDK type of the record the event carries, when it has one.
  payload?: string
  credential?: boolean
  deprecated_alias_of?: string
}

const HEADER =
  "// This file is auto-generated from Spree's event catalog by `rake typelizer:generate`. Do not edit directly.\n"
const RECORD_REFERENCE = 'WebhookRecordReference'

const payloadType = (event: WebhookEvent) => event.payload ?? RECORD_REFERENCE

const payloadTypes = (events: WebhookEvent[]) =>
  [...new Set(events.flatMap(({ payload }) => payload ?? []))].sort()

export function renderWebhookEventTypes(events: WebhookEvent[]): string {
  return `${HEADER}import type {
${payloadTypes(events)
  .map((name) => `  ${name},`)
  .join('\n')}
} from '../../types/generated'

/** The payload of an event whose record has no Store API representation. */
export interface ${RECORD_REFERENCE} {
  id: string
  created_at: string | null
  updated_at: string | null
}

/**
 * Every webhook event Spree publishes, mapped to the record its \`data\`
 * carries. An interface, so an extension adds its own events by
 * declaration merging.
 */
export interface WebhookEventMap {
${events.map(mapLine).join('\n')}
}
`
}

function mapLine(event: WebhookEvent): string {
  const notes: string[] = []
  if (event.deprecated_alias_of) {
    notes.push(`@deprecated Use \`${event.deprecated_alias_of}\` instead.`)
  }
  if (event.credential) {
    notes.push('Carries a live credential: delivered only to endpoints that name this event.')
  }
  const comment = notes.map((note) => `  /** ${note} */\n`).join('')
  return `${comment}  '${event.name}': ${payloadType(event)}`
}

export function renderWebhookEventSchemas(events: WebhookEvent[]): string {
  return `${HEADER}import { z } from 'zod'
import {
${payloadTypes(events)
  .map((name) => `  ${name}Schema,`)
  .join('\n')}
} from '../../zod/generated'

export const ${RECORD_REFERENCE}Schema = z.object({
  id: z.string(),
  created_at: z.string().nullable(),
  updated_at: z.string().nullable(),
})

type WebhookEventName =
${events.map(({ name }) => `  | '${name}'`).join('\n')}

/** The Zod schema for each webhook event's \`data\`, for \`constructWebhookEvent\`'s \`schemas\` option. */
export const webhookEventSchemas: Readonly<Record<WebhookEventName, z.ZodType>> = {
${events.map((event) => `  '${event.name}': ${payloadType(event)}Schema,`).join('\n')}
}
`
}
