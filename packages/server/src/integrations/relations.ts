import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'

export const integrationsRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    dataFeedFiles: {
      dataFeed: r.one.dataFeeds({ from: r.dataFeedFiles.dataFeedId, to: r.dataFeeds.id }),
      market: r.one.markets({ from: r.dataFeedFiles.marketId, to: r.markets.id }),
      files: r.many.files({
        from: r.dataFeedFiles.id,
        to: r.files.resourceId,
        where: { resourceType: 'data_feed_file' },
      }),
    },
    dataFeeds: {
      market: r.one.markets({ from: r.dataFeeds.marketId, to: r.markets.id, where: notDeleted }),
      store: r.one.stores({ from: r.dataFeeds.storeId, to: r.stores.id, where: notDeleted }),
      dataFeedFiles: r.many.dataFeedFiles({ from: r.dataFeeds.id, to: r.dataFeedFiles.dataFeedId }),
    },
    integrationLogs: {
      integration: r.one.integrations({
        from: r.integrationLogs.integrationId,
        to: r.integrations.id,
      }),
    },
    integrations: {
      store: r.one.stores({ from: r.integrations.storeId, to: r.stores.id, where: notDeleted }),
      logs: r.many.integrationLogs({
        from: r.integrations.id,
        to: r.integrationLogs.integrationId,
      }),
    },
    webhookDeliveries: {
      webhookEndpoint: r.one.webhookEndpoints({
        from: r.webhookDeliveries.webhookEndpointId,
        to: r.webhookEndpoints.id,
        where: notDeleted,
      }),
    },
    webhookEndpoints: {
      store: r.one.stores({ from: r.webhookEndpoints.storeId, to: r.stores.id, where: notDeleted }),
      webhookDeliveries: r.many.webhookDeliveries({
        from: r.webhookEndpoints.id,
        to: r.webhookDeliveries.webhookEndpointId,
      }),
    },
  }))
