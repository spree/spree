import type { DataFeed } from '@spree/admin-sdk'
import { requiredMessage } from '@spree/dashboard-ui'
import { z } from 'zod/v4'

export const dataFeedFormSchema = z.object({
  slug: z
    .string()
    .trim()
    .min(1, { error: requiredMessage('slug') }),
  active: z.boolean(),
  market_id: z.string().nullable(),
})

export type DataFeedFormValues = z.infer<typeof dataFeedFormSchema>

export function dataFeedToFormValues(feed: DataFeed): DataFeedFormValues {
  return { slug: feed.slug, active: feed.active, market_id: feed.market_id }
}
