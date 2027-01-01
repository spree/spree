import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const fulfillmentRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    deliveries: {
      ownerFulfillment: whenType(
        r.one.fulfillments({ from: r.deliveries.ownerId, to: r.fulfillments.id }),
        { ownerType: 'fulfillment' },
      ),
      ownerReturn: whenType(r.one.returns({ from: r.deliveries.ownerId, to: r.returns.id }), {
        ownerType: 'return',
      }),
      shippingLabel: r.one.shippingLabels({
        from: r.deliveries.shippingLabelId,
        to: r.shippingLabels.id,
      }),
      store: r.one.stores({ from: r.deliveries.storeId, to: r.stores.id, where: notDeleted }),
    },
    deliveryMethodRuleProducts: {
      deliveryMethodRule: r.one.deliveryMethodRules({
        from: r.deliveryMethodRuleProducts.deliveryMethodRuleId,
        to: r.deliveryMethodRules.id,
      }),
      product: r.one.products({
        from: r.deliveryMethodRuleProducts.productId,
        to: r.products.id,
        where: notDeleted,
      }),
    },
    deliveryMethodRules: {
      deliveryMethod: r.one.deliveryMethods({
        from: r.deliveryMethodRules.deliveryMethodId,
        to: r.deliveryMethods.id,
        where: notDeleted,
      }),
      deliveryMethodRuleProducts: r.many.deliveryMethodRuleProducts({
        from: r.deliveryMethodRules.id,
        to: r.deliveryMethodRuleProducts.deliveryMethodRuleId,
      }),
      products: r.many.products({
        from: r.deliveryMethodRules.id.through(r.deliveryMethodRuleProducts.deliveryMethodRuleId),
        to: r.products.id.through(r.deliveryMethodRuleProducts.productId),
        where: notDeleted,
      }),
    },
    deliveryMethodServices: {
      deliveryMethod: r.one.deliveryMethods({
        from: r.deliveryMethodServices.deliveryMethodId,
        to: r.deliveryMethods.id,
        where: notDeleted,
      }),
    },
    deliveryMethodStockLocations: {
      deliveryMethod: r.one.deliveryMethods({
        from: r.deliveryMethodStockLocations.deliveryMethodId,
        to: r.deliveryMethods.id,
        where: notDeleted,
      }),
      stockLocation: r.one.stockLocations({
        from: r.deliveryMethodStockLocations.stockLocationId,
        to: r.stockLocations.id,
        where: notDeleted,
      }),
    },
    deliveryMethods: {
      deliveryOriginGroup: r.one.deliveryOriginGroups({
        from: r.deliveryMethods.deliveryOriginGroupId,
        to: r.deliveryOriginGroups.id,
      }),
      deliveryProfile: r.one.deliveryProfiles({
        from: r.deliveryMethods.deliveryProfileId,
        to: r.deliveryProfiles.id,
      }),
      deliveryZone: r.one.deliveryZones({
        from: r.deliveryMethods.deliveryZoneId,
        to: r.deliveryZones.id,
      }),
      seller: r.one.sellers({ from: r.deliveryMethods.sellerId, to: r.sellers.id }),
      store: r.one.stores({ from: r.deliveryMethods.storeId, to: r.stores.id, where: notDeleted }),
      taxCategory: r.one.taxCategories({
        from: r.deliveryMethods.taxCategoryId,
        to: r.taxCategories.id,
      }),
      calculator: r.one.calculators({
        from: r.deliveryMethods.id,
        to: r.calculators.calculableId,
        where: { calculableType: 'delivery_method', ...notDeleted },
      }),
      deliveryMethodRules: r.many.deliveryMethodRules({
        from: r.deliveryMethods.id,
        to: r.deliveryMethodRules.deliveryMethodId,
      }),
      deliveryMethodStockLocations: r.many.deliveryMethodStockLocations({
        from: r.deliveryMethods.id,
        to: r.deliveryMethodStockLocations.deliveryMethodId,
      }),
      deliveryRates: r.many.deliveryRates({
        from: r.deliveryMethods.id,
        to: r.deliveryRates.deliveryMethodId,
      }),
      pickupLocations: r.many.stockLocations({
        from: r.deliveryMethods.id.through(r.deliveryMethodStockLocations.deliveryMethodId),
        to: r.stockLocations.id.through(r.deliveryMethodStockLocations.stockLocationId),
        where: notDeleted,
      }),
      services: r.many.deliveryMethodServices({
        from: r.deliveryMethods.id,
        to: r.deliveryMethodServices.deliveryMethodId,
      }),
      customFields: r.many.customFields({
        from: r.deliveryMethods.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'delivery_method' },
      }),
    },
    deliveryOriginGroupLocations: {
      deliveryOriginGroup: r.one.deliveryOriginGroups({
        from: r.deliveryOriginGroupLocations.deliveryOriginGroupId,
        to: r.deliveryOriginGroups.id,
      }),
      stockLocation: r.one.stockLocations({
        from: r.deliveryOriginGroupLocations.stockLocationId,
        to: r.stockLocations.id,
        where: notDeleted,
      }),
    },
    deliveryOriginGroups: {
      deliveryProfile: r.one.deliveryProfiles({
        from: r.deliveryOriginGroups.deliveryProfileId,
        to: r.deliveryProfiles.id,
      }),
      deliveryMethods: r.many.deliveryMethods({
        from: r.deliveryOriginGroups.id,
        to: r.deliveryMethods.deliveryOriginGroupId,
        where: notDeleted,
      }),
      deliveryOriginGroupLocations: r.many.deliveryOriginGroupLocations({
        from: r.deliveryOriginGroups.id,
        to: r.deliveryOriginGroupLocations.deliveryOriginGroupId,
      }),
      deliveryZones: r.many.deliveryZones({
        from: r.deliveryOriginGroups.id,
        to: r.deliveryZones.deliveryOriginGroupId,
      }),
      stockLocations: r.many.stockLocations({
        from: r.deliveryOriginGroups.id.through(
          r.deliveryOriginGroupLocations.deliveryOriginGroupId,
        ),
        to: r.stockLocations.id.through(r.deliveryOriginGroupLocations.stockLocationId),
        where: notDeleted,
      }),
    },
    deliveryProfiles: {
      store: r.one.stores({ from: r.deliveryProfiles.storeId, to: r.stores.id, where: notDeleted }),
      deliveryMethods: r.many.deliveryMethods({
        from: r.deliveryProfiles.id,
        to: r.deliveryMethods.deliveryProfileId,
        where: notDeleted,
      }),
      deliveryOriginGroups: r.many.deliveryOriginGroups({
        from: r.deliveryProfiles.id,
        to: r.deliveryOriginGroups.deliveryProfileId,
      }),
      deliveryZones: r.many.deliveryZones({
        from: r.deliveryProfiles.id,
        to: r.deliveryZones.deliveryProfileId,
      }),
      products: r.many.products({
        from: r.deliveryProfiles.id,
        to: r.products.deliveryProfileId,
        where: notDeleted,
      }),
    },
    deliveryRates: {
      deliveryMethod: r.one.deliveryMethods({
        from: r.deliveryRates.deliveryMethodId,
        to: r.deliveryMethods.id,
      }),
      fulfillment: r.one.fulfillments({
        from: r.deliveryRates.fulfillmentId,
        to: r.fulfillments.id,
      }),
      taxRate: r.one.taxRates({ from: r.deliveryRates.taxRateId, to: r.taxRates.id }),
    },
    deliveryZoneMembers: {
      deliveryZone: r.one.deliveryZones({
        from: r.deliveryZoneMembers.deliveryZoneId,
        to: r.deliveryZones.id,
      }),
    },
    deliveryZones: {
      deliveryOriginGroup: r.one.deliveryOriginGroups({
        from: r.deliveryZones.deliveryOriginGroupId,
        to: r.deliveryOriginGroups.id,
      }),
      deliveryProfile: r.one.deliveryProfiles({
        from: r.deliveryZones.deliveryProfileId,
        to: r.deliveryProfiles.id,
      }),
      store: r.one.stores({ from: r.deliveryZones.storeId, to: r.stores.id, where: notDeleted }),
      deliveryMethods: r.many.deliveryMethods({
        from: r.deliveryZones.id,
        to: r.deliveryMethods.deliveryZoneId,
        where: notDeleted,
      }),
      members: r.many.deliveryZoneMembers({
        from: r.deliveryZones.id,
        to: r.deliveryZoneMembers.deliveryZoneId,
      }),
    },
    fulfillmentItems: {
      fulfillment: r.one.fulfillments({
        from: r.fulfillmentItems.fulfillmentId,
        to: r.fulfillments.id,
      }),
      lineItem: r.one.lineItems({ from: r.fulfillmentItems.lineItemId, to: r.lineItems.id }),
      order: r.one.orders({ from: r.fulfillmentItems.orderId, to: r.orders.id }),
      variant: r.one.variants({ from: r.fulfillmentItems.variantId, to: r.variants.id }),
      returnLineItems: r.many.returnLineItems({
        from: r.fulfillmentItems.id,
        to: r.returnLineItems.fulfillmentItemId,
      }),
    },
    fulfillments: {
      address: r.one.addresses({ from: r.fulfillments.addressId, to: r.addresses.id }),
      cart: r.one.carts({ from: r.fulfillments.cartId, to: r.carts.id }),
      order: r.one.orders({ from: r.fulfillments.orderId, to: r.orders.id }),
      stockLocation: r.one.stockLocations({
        from: r.fulfillments.stockLocationId,
        to: r.stockLocations.id,
      }),
      deliveries: r.many.deliveries({
        from: r.fulfillments.id,
        to: r.deliveries.ownerId,
        where: { ownerType: 'fulfillment' },
      }),
      deliveryRates: r.many.deliveryRates({
        from: r.fulfillments.id,
        to: r.deliveryRates.fulfillmentId,
      }),
      discounts: r.many.discounts({ from: r.fulfillments.id, to: r.discounts.fulfillmentId }),
      fees: r.many.fees({ from: r.fulfillments.id, to: r.fees.fulfillmentId }),
      fulfillmentItems: r.many.fulfillmentItems({
        from: r.fulfillments.id,
        to: r.fulfillmentItems.fulfillmentId,
      }),
      selectedDeliveryRate: r.one.deliveryRates({
        from: r.fulfillments.id,
        to: r.deliveryRates.fulfillmentId,
        where: { selected: true },
      }),
      shippingLabels: r.many.shippingLabels({
        from: r.fulfillments.id,
        to: r.shippingLabels.ownerId,
        where: { ownerType: 'fulfillment' },
      }),
      stockMovements: r.many.stockMovements({
        from: r.fulfillments.id,
        to: r.stockMovements.fulfillmentId,
      }),
      taxLines: r.many.taxLines({ from: r.fulfillments.id, to: r.taxLines.fulfillmentId }),
      customFields: r.many.customFields({
        from: r.fulfillments.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'fulfillment' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.fulfillments.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'fulfillment' },
      }),
    },
    orderRoutingRules: {
      channel: r.one.channels({ from: r.orderRoutingRules.channelId, to: r.channels.id }),
      store: r.one.stores({
        from: r.orderRoutingRules.storeId,
        to: r.stores.id,
        where: notDeleted,
      }),
    },
    packageTypes: {
      seller: r.one.sellers({ from: r.packageTypes.sellerId, to: r.sellers.id }),
      store: r.one.stores({ from: r.packageTypes.storeId, to: r.stores.id, where: notDeleted }),
      variants: r.many.variants({
        from: r.packageTypes.id,
        to: r.variants.cartonPackageTypeId,
        where: notDeleted,
      }),
    },
    shippingLabels: {
      integration: r.one.integrations({
        from: r.shippingLabels.integrationId,
        to: r.integrations.id,
      }),
      ownerFulfillment: whenType(
        r.one.fulfillments({ from: r.shippingLabels.ownerId, to: r.fulfillments.id }),
        { ownerType: 'fulfillment' },
      ),
      ownerReturn: whenType(r.one.returns({ from: r.shippingLabels.ownerId, to: r.returns.id }), {
        ownerType: 'return',
      }),
      store: r.one.stores({ from: r.shippingLabels.storeId, to: r.stores.id, where: notDeleted }),
      delivery: r.one.deliveries({ from: r.shippingLabels.id, to: r.deliveries.shippingLabelId }),
      files: r.many.files({
        from: r.shippingLabels.id,
        to: r.files.resourceId,
        where: { resourceType: 'shipping_label' },
      }),
    },
  }))
