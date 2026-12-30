import { defineRelationsPart } from 'drizzle-orm'
import type * as schema from '../db/schema'

export const ordersRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    carts: {
      customer: r.one.customers({ from: r.carts.customerId, to: r.customers.id }),
      billAddress: r.one.addresses({ from: r.carts.billAddressId, to: r.addresses.id }),
      shipAddress: r.one.addresses({ from: r.carts.shipAddressId, to: r.addresses.id }),
      lineItems: r.many.lineItems({ from: r.carts.id, to: r.lineItems.cartId }),
      order: r.one.orders({ from: r.carts.id, to: r.orders.cartId }),
      customFields: r.many.customFields({
        from: r.carts.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'cart' },
      }),
      files: r.many.files({
        from: r.carts.id,
        to: r.files.resourceId,
        where: { resourceType: 'cart' },
      }),
    },
    lineItems: {
      cart: r.one.carts({ from: r.lineItems.cartId, to: r.carts.id }),
      order: r.one.orders({ from: r.lineItems.orderId, to: r.orders.id }),
      /** Also when it was deleted since. */
      variant: r.one.variants({ from: r.lineItems.variantId, to: r.variants.id }),
      customFields: r.many.customFields({
        from: r.lineItems.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'line_item' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.lineItems.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'line_item' },
      }),
    },
    orders: {
      cart: r.one.carts({ from: r.orders.cartId, to: r.carts.id }),
      customer: r.one.customers({ from: r.orders.customerId, to: r.customers.id }),
      billAddress: r.one.addresses({ from: r.orders.billAddressId, to: r.addresses.id }),
      shipAddress: r.one.addresses({ from: r.orders.shipAddressId, to: r.addresses.id }),
      lineItems: r.many.lineItems({ from: r.orders.id, to: r.lineItems.orderId }),
      customFields: r.many.customFields({
        from: r.orders.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'order' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.orders.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'order' },
      }),
      files: r.many.files({
        from: r.orders.id,
        to: r.files.resourceId,
        where: { resourceType: 'order' },
      }),
    },
  }))
