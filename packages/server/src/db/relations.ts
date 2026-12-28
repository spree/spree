/**
 * The associations Rails declares between the covered tables. A relation to a
 * table with `deletedAt` leaves out deleted rows wherever Rails does.
 *
 * An association through another association, such as `products` of an order, has
 * no relation: read it through the one in between (`lineItems`, then `variant`).
 * Neither has one whose target is not covered, such as `created_by` of an order.
 */
import { defineRelations, type One } from 'drizzle-orm'
import { notDeleted } from './columns'
import { cartFilters, orderFilters } from './models'
import { schema } from './schema'

/**
 * One target of a polymorphic `belongs_to`. The condition is on the row that
 * holds the type, not on the target, so unlike in Rails a soft-deleted target is
 * returned; check its `deletedAt`.
 */
function whenType<Relation extends One<string>>(relation: Relation, where: Record<string, string>) {
  return Object.assign(relation, { where, isFilterReversed: true })
}

export const relations = defineRelations(schema, (r) => ({
  addresses: {
    ownerCustomer: whenType(r.one.customers({ from: r.addresses.ownerId, to: r.customers.id }), {
      ownerType: 'customer',
    }),
  },
  carts: {
    customer: r.one.customers({ from: r.carts.customerId, to: r.customers.id }),
    billAddress: r.one.addresses({ from: r.carts.billAddressId, to: r.addresses.id }),
    shipAddress: r.one.addresses({ from: r.carts.shipAddressId, to: r.addresses.id }),
    lineItems: r.many.lineItems({ from: r.carts.id, to: r.lineItems.cartId }),
    order: r.one.orders({ from: r.carts.id, to: r.orders.cartId }),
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
      where: cartFilters.incomplete,
    }),
    orders: r.many.orders({ from: r.customers.id, to: r.orders.customerId }),
    completedOrders: r.many.orders({
      from: r.customers.id,
      to: r.orders.customerId,
      where: orderFilters.complete,
    }),
  },
  lineItems: {
    cart: r.one.carts({ from: r.lineItems.cartId, to: r.carts.id }),
    order: r.one.orders({ from: r.lineItems.orderId, to: r.orders.id }),
    /** Also when it was deleted since. */
    variant: r.one.variants({ from: r.lineItems.variantId, to: r.variants.id }),
  },
  media: {
    viewableProduct: whenType(r.one.products({ from: r.media.viewableId, to: r.products.id }), {
      viewableType: 'product',
    }),
    viewableVariant: whenType(r.one.variants({ from: r.media.viewableId, to: r.variants.id }), {
      viewableType: 'variant',
    }),
    variantMedia: r.many.variantMedia({ from: r.media.id, to: r.variantMedia.mediaId }),
    variants: r.many.variants({
      from: r.media.id.through(r.variantMedia.mediaId),
      to: r.variants.id.through(r.variantMedia.variantId),
      where: notDeleted,
    }),
  },
  orders: {
    cart: r.one.carts({ from: r.orders.cartId, to: r.carts.id }),
    customer: r.one.customers({ from: r.orders.customerId, to: r.customers.id }),
    billAddress: r.one.addresses({ from: r.orders.billAddressId, to: r.addresses.id }),
    shipAddress: r.one.addresses({ from: r.orders.shipAddressId, to: r.addresses.id }),
    lineItems: r.many.lineItems({ from: r.orders.id, to: r.lineItems.orderId }),
  },
  productTranslations: {
    product: r.one.products({
      from: r.productTranslations.productId,
      to: r.products.id,
      where: notDeleted,
    }),
  },
  products: {
    translations: r.many.productTranslations({
      from: r.products.id,
      to: r.productTranslations.productId,
    }),
    variants: r.many.variants({
      from: r.products.id,
      to: r.variants.productId,
      where: notDeleted,
    }),
    defaultVariant: r.one.variants({
      from: r.products.defaultVariantId,
      to: r.variants.id,
      where: notDeleted,
    }),
    media: r.many.media({
      from: r.products.id,
      to: r.media.viewableId,
      where: { viewableType: 'product' },
    }),
    primaryMedia: r.one.media({ from: r.products.primaryMediaId, to: r.media.id }),
  },
  variantMedia: {
    media: r.one.media({ from: r.variantMedia.mediaId, to: r.media.id }),
    variant: r.one.variants({
      from: r.variantMedia.variantId,
      to: r.variants.id,
      where: notDeleted,
    }),
  },
  variants: {
    /** Also when it was deleted since. */
    product: r.one.products({ from: r.variants.productId, to: r.products.id }),
    lineItems: r.many.lineItems({ from: r.variants.id, to: r.lineItems.variantId }),
    /** Media that belong to the variant itself. */
    images: r.many.media({
      from: r.variants.id,
      to: r.media.viewableId,
      where: { viewableType: 'variant' },
    }),
    variantMedia: r.many.variantMedia({ from: r.variants.id, to: r.variantMedia.variantId }),
    /** The product's media that show the variant. */
    associatedMedia: r.many.media({
      from: r.variants.id.through(r.variantMedia.variantId),
      to: r.media.id.through(r.variantMedia.mediaId),
    }),
    primaryMedia: r.one.media({ from: r.variants.primaryMediaId, to: r.media.id }),
  },
}))
