import { ID_PREFIXES } from '@spree/core'
import { boolean, index, integer, snakeCase, uniqueIndex } from 'drizzle-orm/pg-core'
import { preferences, prefixedId, timestamps, typeName } from '../../db/columns'

const ORDER_ROUTING_RULE_CLASSES = {
  default_location: 'Spree::OrderRouting::Rules::DefaultLocation',
  minimize_splits: 'Spree::OrderRouting::Rules::MinimizeSplits',
  preferred_location: 'Spree::OrderRouting::Rules::PreferredLocation',
}

export const orderRoutingRules = snakeCase.table(
  'spree_order_routing_rules',
  {
    id: prefixedId(ID_PREFIXES.order_routing_rule).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    type: typeName(ORDER_ROUTING_RULE_CLASSES).notNull(),
    channelId: prefixedId(ID_PREFIXES.channel).notNull(),
    position: integer().notNull(),
    active: boolean().notNull(),
    preferences: preferences(),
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
