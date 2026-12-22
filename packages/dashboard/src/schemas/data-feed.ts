import type { DataFeed, DataFeedUpdateParams } from '@spree/admin-sdk'
import { requiredMessage } from '@spree/dashboard-ui'
import { z } from 'zod/v4'

export const dataFeedFormSchema = z.object({
  type: z.string().min(1, { error: requiredMessage('data_feed.type') }),
  name: z
    .string()
    .trim()
    .min(1, { error: requiredMessage('name') }),
  slug: z.string().trim(),
  active: z.boolean(),
})

export type DataFeedFormValues = z.infer<typeof dataFeedFormSchema>

export const DATA_FEED_DEFAULTS: DataFeedFormValues = {
  type: 'google',
  name: '',
  slug: '',
  active: true,
}

export function dataFeedToFormValues(feed: DataFeed): DataFeedFormValues {
  return { type: feed.type, name: feed.name, slug: feed.slug, active: feed.active }
}

export function dataFeedValuesToParams({ name, slug, active }: DataFeedFormValues) {
  return {
    name,
    // Left out when blank, so a feed keeps its address.
    ...(slug ? { slug } : {}),
    active,
  } satisfies DataFeedUpdateParams
}
