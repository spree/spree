/**
 * The associations Rails declares between the covered tables. A relation to a
 * table with `deletedAt` leaves out deleted rows wherever Rails does.
 *
 * An association through another association, such as `products` of an order, has
 * no relation: read it through the one in between (`lineItems`, then `variant`).
 * Neither has one whose target is not covered, such as `created_by` of an order.
 *
 * Custom fields, external references and files can belong to many kinds of record, so
 * they are read from the record's side: `product.customFields`.
 */
import { defineRelations, type One } from 'drizzle-orm'
import { notDeleted } from './columns'
import * as schema from './schema'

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
    customFields: r.many.customFields({
      from: r.addresses.id,
      to: r.customFields.resourceId,
      where: { resourceType: 'address' },
    }),
  },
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
  customFieldChoices: {
    customFieldDefinition: r.one.customFieldDefinitions({
      from: r.customFieldChoices.customFieldDefinitionId,
      to: r.customFieldDefinitions.id,
    }),
    translations: r.many.customFieldChoiceTranslations({
      from: r.customFieldChoices.id,
      to: r.customFieldChoiceTranslations.customFieldChoiceId,
    }),
  },
  customFieldChoiceTranslations: {
    customFieldChoice: r.one.customFieldChoices({
      from: r.customFieldChoiceTranslations.customFieldChoiceId,
      to: r.customFieldChoices.id,
    }),
  },
  customFieldDefinitions: {
    choices: r.many.customFieldChoices({
      from: r.customFieldDefinitions.id,
      to: r.customFieldChoices.customFieldDefinitionId,
    }),
    customFields: r.many.customFields({
      from: r.customFieldDefinitions.id,
      to: r.customFields.customFieldDefinitionId,
    }),
    translations: r.many.customFieldDefinitionTranslations({
      from: r.customFieldDefinitions.id,
      to: r.customFieldDefinitionTranslations.customFieldDefinitionId,
    }),
  },
  customFieldDefinitionTranslations: {
    customFieldDefinition: r.one.customFieldDefinitions({
      from: r.customFieldDefinitionTranslations.customFieldDefinitionId,
      to: r.customFieldDefinitions.id,
    }),
  },
  customFields: {
    customFieldDefinition: r.one.customFieldDefinitions({
      from: r.customFields.customFieldDefinitionId,
      to: r.customFieldDefinitions.id,
    }),
    translations: r.many.customFieldTranslations({
      from: r.customFields.id,
      to: r.customFieldTranslations.customFieldId,
    }),
  },
  customFieldTranslations: {
    customField: r.one.customFields({
      from: r.customFieldTranslations.customFieldId,
      to: r.customFields.id,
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
    customFields: r.many.customFields({
      from: r.media.id,
      to: r.customFields.resourceId,
      where: { resourceType: 'media' },
    }),
    externalReferences: r.many.externalReferences({
      from: r.media.id,
      to: r.externalReferences.resourceId,
      where: { resourceType: 'media' },
    }),
    files: r.many.files({
      from: r.media.id,
      to: r.files.resourceId,
      where: { resourceType: 'media' },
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
    customFields: r.many.customFields({
      from: r.products.id,
      to: r.customFields.resourceId,
      where: { resourceType: 'product' },
    }),
    externalReferences: r.many.externalReferences({
      from: r.products.id,
      to: r.externalReferences.resourceId,
      where: { resourceType: 'product' },
    }),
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
    customFields: r.many.customFields({
      from: r.variants.id,
      to: r.customFields.resourceId,
      where: { resourceType: 'variant' },
    }),
    externalReferences: r.many.externalReferences({
      from: r.variants.id,
      to: r.externalReferences.resourceId,
      where: { resourceType: 'variant' },
    }),
  },
}))
