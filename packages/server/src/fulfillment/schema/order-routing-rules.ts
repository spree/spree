import { ID_PREFIXES } from '@spree/core'
import { boolean, index, integer, snakeCase, uniqueIndex } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps, typeName } from '../../db/columns'
import { type PreferencesByType, preferences } from '../../db/preferences'
import {
  ORDER_ROUTING_RULE_PREFERENCES,
  type OrderRoutingRulePreferencesMap,
} from './preferences.generated'

const ORDER_ROUTING_RULE_TYPES = [
  'default_location',
  'minimize_splits',
  'preferred_location',
] as const

export const orderRoutingRules = snakeCase.table(
  'spree_order_routing_rules',
  {
    id: prefixedId(ID_PREFIXES.order_routing_rule).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    type: typeName(ORDER_ROUTING_RULE_TYPES, { module: 'Spree::OrderRouting::Rules' }).notNull(),
    channelId: prefixedId(ID_PREFIXES.channel).notNull(),
    position: integer().notNull(),
    active: boolean().notNull(),
    preferences: preferences<PreferencesByType<OrderRoutingRulePreferencesMap>>(
      ORDER_ROUTING_RULE_PREFERENCES,
      'type',
    ),
    ...timestamps,
  },
  (t) => [
    index().on(t.channelId),
    index().on(t.channelId, t.active, t.position),
    index().on(t.channelId, t.position),
    uniqueIndex().on(t.channelId, t.type),
    index().on(t.storeId),
    index().on(t.type),
  ],
)

export type OrderRoutingRule = typeof orderRoutingRules.$inferSelect
export type OrderRoutingRuleId = OrderRoutingRule['id']
