import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const customersRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    addresses: {
      ownerCustomer: whenType(r.one.customers({ from: r.addresses.ownerId, to: r.customers.id }), {
        ownerType: 'customer',
      }),
      customFields: r.many.customFields({
        from: r.addresses.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'address' },
      }),
    },
    customers: {
      /** The address book. */
      addresses: r.many.addresses({
        from: r.customers.id,
        to: r.addresses.ownerId,
        where: { ownerType: 'customer', ...notDeleted },
      }),
      billAddress: r.one.addresses({ from: r.customers.billAddressId, to: r.addresses.id }),
      shipAddress: r.one.addresses({ from: r.customers.shipAddressId, to: r.addresses.id }),
      /** Open and abandoned carts, not the ones that became orders. */
      carts: r.many.carts({
        from: r.customers.id,
        to: r.carts.customerId,
        where: schema.cartFilters.incomplete,
      }),
      orders: r.many.orders({ from: r.customers.id, to: r.orders.customerId }),
      completedOrders: r.many.orders({
        from: r.customers.id,
        to: r.orders.customerId,
        where: schema.orderFilters.complete,
      }),
      customFields: r.many.customFields({
        from: r.customers.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'customer' },
      }),
      files: r.many.files({
        from: r.customers.id,
        to: r.files.resourceId,
        where: { resourceType: 'customer' },
      }),
    },
  }))
