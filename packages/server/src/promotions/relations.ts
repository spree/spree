import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const promotionsRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    calculators: {
      calculableDeliveryMethod: whenType(
        r.one.deliveryMethods({ from: r.calculators.calculableId, to: r.deliveryMethods.id }),
        { calculableType: 'delivery_method' },
      ),
      calculablePromotionAction: whenType(
        r.one.promotionActions({ from: r.calculators.calculableId, to: r.promotionActions.id }),
        { calculableType: 'promotion_action' },
      ),
    },
    couponCodes: {
      cart: r.one.carts({ from: r.couponCodes.cartId, to: r.carts.id }),
      order: r.one.orders({ from: r.couponCodes.orderId, to: r.orders.id }),
      promotion: r.one.promotions({ from: r.couponCodes.promotionId, to: r.promotions.id }),
    },
    orderPromotions: {
      cart: r.one.carts({ from: r.orderPromotions.cartId, to: r.carts.id }),
      order: r.one.orders({ from: r.orderPromotions.orderId, to: r.orders.id }),
      promotion: r.one.promotions({ from: r.orderPromotions.promotionId, to: r.promotions.id }),
    },
    productPromotionRules: {
      product: r.one.products({
        from: r.productPromotionRules.productId,
        to: r.products.id,
        where: notDeleted,
      }),
      promotionRule: r.one.promotionRules({
        from: r.productPromotionRules.promotionRuleId,
        to: r.promotionRules.id,
      }),
    },
    promotionActionLineItems: {
      promotionAction: r.one.promotionActions({
        from: r.promotionActionLineItems.promotionActionId,
        to: r.promotionActions.id,
        where: { type: 'create_line_items', ...notDeleted },
      }),
      variant: r.one.variants({
        from: r.promotionActionLineItems.variantId,
        to: r.variants.id,
        where: notDeleted,
      }),
    },
    promotionActions: {
      promotion: r.one.promotions({ from: r.promotionActions.promotionId, to: r.promotions.id }),
      calculator: r.one.calculators({
        from: r.promotionActions.id,
        to: r.calculators.calculableId,
        where: { calculableType: 'promotion_action', ...notDeleted },
      }),
      promotionActionLineItems: r.many.promotionActionLineItems({
        from: r.promotionActions.id,
        to: r.promotionActionLineItems.promotionActionId,
      }),
    },
    promotionCategories: {
      promotions: r.many.promotions({
        from: r.promotionCategories.id,
        to: r.promotions.promotionCategoryId,
      }),
    },
    promotionRuleCategories: {
      category: r.one.categories({
        from: r.promotionRuleCategories.categoryId,
        to: r.categories.id,
      }),
      promotionRule: r.one.promotionRules({
        from: r.promotionRuleCategories.promotionRuleId,
        to: r.promotionRules.id,
      }),
    },
    promotionRuleCollections: {
      collection: r.one.collections({
        from: r.promotionRuleCollections.collectionId,
        to: r.collections.id,
      }),
      promotionRule: r.one.promotionRules({
        from: r.promotionRuleCollections.promotionRuleId,
        to: r.promotionRules.id,
      }),
    },
    promotionRuleUsers: {
      customer: r.one.customers({ from: r.promotionRuleUsers.customerId, to: r.customers.id }),
      promotionRule: r.one.promotionRules({
        from: r.promotionRuleUsers.promotionRuleId,
        to: r.promotionRules.id,
      }),
    },
    promotionRules: {
      promotion: r.one.promotions({ from: r.promotionRules.promotionId, to: r.promotions.id }),
      categories: r.many.categories({
        from: r.promotionRules.id.through(r.promotionRuleCategories.promotionRuleId),
        to: r.categories.id.through(r.promotionRuleCategories.categoryId),
      }),
      collections: r.many.collections({
        from: r.promotionRules.id.through(r.promotionRuleCollections.promotionRuleId),
        to: r.collections.id.through(r.promotionRuleCollections.collectionId),
      }),
      customers: r.many.customers({
        from: r.promotionRules.id.through(r.promotionRuleUsers.promotionRuleId),
        to: r.customers.id.through(r.promotionRuleUsers.customerId),
      }),
      productPromotionRules: r.many.productPromotionRules({
        from: r.promotionRules.id,
        to: r.productPromotionRules.promotionRuleId,
      }),
      products: r.many.products({
        from: r.promotionRules.id.through(r.productPromotionRules.promotionRuleId),
        to: r.products.id.through(r.productPromotionRules.productId),
        where: notDeleted,
      }),
      promotionRuleCategories: r.many.promotionRuleCategories({
        from: r.promotionRules.id,
        to: r.promotionRuleCategories.promotionRuleId,
      }),
      promotionRuleCollections: r.many.promotionRuleCollections({
        from: r.promotionRules.id,
        to: r.promotionRuleCollections.promotionRuleId,
      }),
      promotionRuleUsers: r.many.promotionRuleUsers({
        from: r.promotionRules.id,
        to: r.promotionRuleUsers.promotionRuleId,
      }),
    },
    promotions: {
      promotionCategory: r.one.promotionCategories({
        from: r.promotions.promotionCategoryId,
        to: r.promotionCategories.id,
      }),
      store: r.one.stores({ from: r.promotions.storeId, to: r.stores.id, where: notDeleted }),
      couponCodes: r.many.couponCodes({
        from: r.promotions.id,
        to: r.couponCodes.promotionId,
        where: notDeleted,
      }),
      orderPromotions: r.many.orderPromotions({
        from: r.promotions.id,
        to: r.orderPromotions.promotionId,
      }),
      promotionActions: r.many.promotionActions({
        from: r.promotions.id,
        to: r.promotionActions.promotionId,
        where: notDeleted,
      }),
      promotionRules: r.many.promotionRules({
        from: r.promotions.id,
        to: r.promotionRules.promotionId,
      }),
      customFields: r.many.customFields({
        from: r.promotions.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'promotion' },
      }),
    },
  }))
