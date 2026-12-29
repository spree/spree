import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const catalogRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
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
