import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const catalogRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    catalogAssignments: {
      assignableCompany: whenType(
        r.one.companies({ from: r.catalogAssignments.assignableId, to: r.companies.id }),
        { assignableType: 'company' },
      ),
      assignableCustomerGroup: whenType(
        r.one.customerGroups({ from: r.catalogAssignments.assignableId, to: r.customerGroups.id }),
        { assignableType: 'customer_group' },
      ),
      catalog: r.one.catalogs({
        from: r.catalogAssignments.catalogId,
        to: r.catalogs.id,
        where: notDeleted,
      }),
    },
    catalogOrderMinimums: {
      catalog: r.one.catalogs({
        from: r.catalogOrderMinimums.catalogId,
        to: r.catalogs.id,
        where: notDeleted,
      }),
    },
    catalogProducts: {
      catalog: r.one.catalogs({
        from: r.catalogProducts.catalogId,
        to: r.catalogs.id,
        where: notDeleted,
      }),
      product: r.one.products({
        from: r.catalogProducts.productId,
        to: r.products.id,
        where: notDeleted,
      }),
    },
    catalogQuantityRules: {
      catalog: r.one.catalogs({
        from: r.catalogQuantityRules.catalogId,
        to: r.catalogs.id,
        where: notDeleted,
      }),
      variant: r.one.variants({
        from: r.catalogQuantityRules.variantId,
        to: r.variants.id,
        where: notDeleted,
      }),
    },
    catalogs: {
      store: r.one.stores({ from: r.catalogs.storeId, to: r.stores.id, where: notDeleted }),
      catalogAssignments: r.many.catalogAssignments({
        from: r.catalogs.id,
        to: r.catalogAssignments.catalogId,
      }),
      catalogProducts: r.many.catalogProducts({
        from: r.catalogs.id,
        to: r.catalogProducts.catalogId,
      }),
      orderMinimums: r.many.catalogOrderMinimums({
        from: r.catalogs.id,
        to: r.catalogOrderMinimums.catalogId,
      }),
      priceList: r.one.priceLists({
        from: r.catalogs.id,
        to: r.priceLists.catalogId,
        where: notDeleted,
      }),
      quantityRules: r.many.catalogQuantityRules({
        from: r.catalogs.id,
        to: r.catalogQuantityRules.catalogId,
      }),
    },
    categories: {
      parent: r.one.categories({ from: r.categories.parentId, to: r.categories.id }),
      store: r.one.stores({ from: r.categories.storeId, to: r.stores.id, where: notDeleted }),
      children: r.many.categories({ from: r.categories.id, to: r.categories.parentId }),
      media: r.many.media({
        from: r.categories.id,
        to: r.media.viewableId,
        where: { viewableType: 'category' },
      }),
      productCategories: r.many.productCategories({
        from: r.categories.id,
        to: r.productCategories.categoryId,
      }),
      productTypeCategories: r.many.productTypeCategories({
        from: r.categories.id,
        to: r.productTypeCategories.categoryId,
      }),
      productTypes: r.many.productTypes({
        from: r.categories.id.through(r.productTypeCategories.categoryId),
        to: r.productTypes.id.through(r.productTypeCategories.productTypeId),
      }),
      promotionRuleCategories: r.many.promotionRuleCategories({
        from: r.categories.id,
        to: r.promotionRuleCategories.categoryId,
      }),
      promotionRules: r.many.promotionRules({
        from: r.categories.id.through(r.promotionRuleCategories.categoryId),
        to: r.promotionRules.id.through(r.promotionRuleCategories.promotionRuleId),
      }),
      publications: r.many.categoryPublications({
        from: r.categories.id,
        to: r.categoryPublications.categoryId,
      }),
      translations: r.many.categoryTranslations({
        from: r.categories.id,
        to: r.categoryTranslations.categoryId,
      }),
      customFields: r.many.customFields({
        from: r.categories.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'category' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.categories.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'category' },
      }),
      files: r.many.files({
        from: r.categories.id,
        to: r.files.resourceId,
        where: { resourceType: 'category' },
      }),
    },
    categoryPublications: {
      category: r.one.categories({ from: r.categoryPublications.categoryId, to: r.categories.id }),
      channel: r.one.channels({ from: r.categoryPublications.channelId, to: r.channels.id }),
    },
    categoryTranslations: {
      category: r.one.categories({ from: r.categoryTranslations.categoryId, to: r.categories.id }),
    },
    collectionExclusions: {
      collection: r.one.collections({
        from: r.collectionExclusions.collectionId,
        to: r.collections.id,
      }),
      product: r.one.products({
        from: r.collectionExclusions.productId,
        to: r.products.id,
        where: notDeleted,
      }),
    },
    collectionPublications: {
      channel: r.one.channels({ from: r.collectionPublications.channelId, to: r.channels.id }),
      collection: r.one.collections({
        from: r.collectionPublications.collectionId,
        to: r.collections.id,
      }),
    },
    collectionRules: {
      collection: r.one.collections({ from: r.collectionRules.collectionId, to: r.collections.id }),
    },
    collectionTranslations: {
      collection: r.one.collections({
        from: r.collectionTranslations.collectionId,
        to: r.collections.id,
      }),
    },
    collections: {
      store: r.one.stores({ from: r.collections.storeId, to: r.stores.id, where: notDeleted }),
      exclusions: r.many.collectionExclusions({
        from: r.collections.id,
        to: r.collectionExclusions.collectionId,
      }),
      media: r.many.media({
        from: r.collections.id,
        to: r.media.viewableId,
        where: { viewableType: 'collection' },
      }),
      productCollections: r.many.productCollections({
        from: r.collections.id,
        to: r.productCollections.collectionId,
      }),
      promotionRuleCollections: r.many.promotionRuleCollections({
        from: r.collections.id,
        to: r.promotionRuleCollections.collectionId,
      }),
      publications: r.many.collectionPublications({
        from: r.collections.id,
        to: r.collectionPublications.collectionId,
      }),
      rules: r.many.collectionRules({ from: r.collections.id, to: r.collectionRules.collectionId }),
      translations: r.many.collectionTranslations({
        from: r.collections.id,
        to: r.collectionTranslations.collectionId,
      }),
      customFields: r.many.customFields({
        from: r.collections.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'collection' },
      }),
      files: r.many.files({
        from: r.collections.id,
        to: r.files.resourceId,
        where: { resourceType: 'collection' },
      }),
    },
    digitalAssets: {
      variant: r.one.variants({
        from: r.digitalAssets.variantId,
        to: r.variants.id,
        where: notDeleted,
      }),
      digitalLinks: r.many.digitalLinks({
        from: r.digitalAssets.id,
        to: r.digitalLinks.digitalAssetId,
      }),
      files: r.many.files({
        from: r.digitalAssets.id,
        to: r.files.resourceId,
        where: { resourceType: 'digital_asset' },
      }),
    },
    digitalLinks: {
      digitalAsset: r.one.digitalAssets({
        from: r.digitalLinks.digitalAssetId,
        to: r.digitalAssets.id,
      }),
      lineItem: r.one.lineItems({ from: r.digitalLinks.lineItemId, to: r.lineItems.id }),
    },
    media: {
      store: r.one.stores({ from: r.media.storeId, to: r.stores.id, where: notDeleted }),
      viewableCategory: whenType(
        r.one.categories({ from: r.media.viewableId, to: r.categories.id }),
        { viewableType: 'category' },
      ),
      viewableCollection: whenType(
        r.one.collections({ from: r.media.viewableId, to: r.collections.id }),
        { viewableType: 'collection' },
      ),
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
    optionTypeProductTypes: {
      optionType: r.one.optionTypes({
        from: r.optionTypeProductTypes.optionTypeId,
        to: r.optionTypes.id,
      }),
      productType: r.one.productTypes({
        from: r.optionTypeProductTypes.productTypeId,
        to: r.productTypes.id,
      }),
    },
    optionTypeTranslations: {
      optionType: r.one.optionTypes({
        from: r.optionTypeTranslations.optionTypeId,
        to: r.optionTypes.id,
      }),
    },
    optionTypes: {
      addedBySeller: r.one.sellers({ from: r.optionTypes.addedBySellerId, to: r.sellers.id }),
      store: r.one.stores({ from: r.optionTypes.storeId, to: r.stores.id, where: notDeleted }),
      optionTypeProductTypes: r.many.optionTypeProductTypes({
        from: r.optionTypes.id,
        to: r.optionTypeProductTypes.optionTypeId,
      }),
      optionValues: r.many.optionValues({
        from: r.optionTypes.id,
        to: r.optionValues.optionTypeId,
      }),
      productOptionTypes: r.many.productOptionTypes({
        from: r.optionTypes.id,
        to: r.productOptionTypes.optionTypeId,
      }),
      productTypes: r.many.productTypes({
        from: r.optionTypes.id.through(r.optionTypeProductTypes.optionTypeId),
        to: r.productTypes.id.through(r.optionTypeProductTypes.productTypeId),
      }),
      products: r.many.products({
        from: r.optionTypes.id.through(r.productOptionTypes.optionTypeId),
        to: r.products.id.through(r.productOptionTypes.productId),
        where: notDeleted,
      }),
      translations: r.many.optionTypeTranslations({
        from: r.optionTypes.id,
        to: r.optionTypeTranslations.optionTypeId,
      }),
      customFields: r.many.customFields({
        from: r.optionTypes.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'option_type' },
      }),
    },
    optionValueTranslations: {
      optionValue: r.one.optionValues({
        from: r.optionValueTranslations.optionValueId,
        to: r.optionValues.id,
      }),
    },
    optionValueVariants: {
      optionValue: r.one.optionValues({
        from: r.optionValueVariants.optionValueId,
        to: r.optionValues.id,
      }),
      variant: r.one.variants({
        from: r.optionValueVariants.variantId,
        to: r.variants.id,
        where: notDeleted,
      }),
    },
    optionValues: {
      addedBySeller: r.one.sellers({ from: r.optionValues.addedBySellerId, to: r.sellers.id }),
      optionType: r.one.optionTypes({ from: r.optionValues.optionTypeId, to: r.optionTypes.id }),
      optionValueVariants: r.many.optionValueVariants({
        from: r.optionValues.id,
        to: r.optionValueVariants.optionValueId,
      }),
      translations: r.many.optionValueTranslations({
        from: r.optionValues.id,
        to: r.optionValueTranslations.optionValueId,
      }),
      variants: r.many.variants({
        from: r.optionValues.id.through(r.optionValueVariants.optionValueId),
        to: r.variants.id.through(r.optionValueVariants.variantId),
        where: notDeleted,
      }),
      customFields: r.many.customFields({
        from: r.optionValues.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'option_value' },
      }),
      files: r.many.files({
        from: r.optionValues.id,
        to: r.files.resourceId,
        where: { resourceType: 'option_value' },
      }),
    },
    priceAdjustmentTiers: {
      priceList: r.one.priceLists({
        from: r.priceAdjustmentTiers.priceListId,
        to: r.priceLists.id,
        where: notDeleted,
      }),
    },
    priceHistories: {
      price: r.one.prices({ from: r.priceHistories.priceId, to: r.prices.id, where: notDeleted }),
      variant: r.one.variants({ from: r.priceHistories.variantId, to: r.variants.id }),
    },
    priceLists: {
      catalog: r.one.catalogs({
        from: r.priceLists.catalogId,
        to: r.catalogs.id,
        where: notDeleted,
      }),
      store: r.one.stores({ from: r.priceLists.storeId, to: r.stores.id, where: notDeleted }),
      priceAdjustmentTiers: r.many.priceAdjustmentTiers({
        from: r.priceLists.id,
        to: r.priceAdjustmentTiers.priceListId,
      }),
      priceRules: r.many.priceRules({ from: r.priceLists.id, to: r.priceRules.priceListId }),
      prices: r.many.prices({ from: r.priceLists.id, to: r.prices.priceListId, where: notDeleted }),
    },
    priceRules: {
      priceList: r.one.priceLists({
        from: r.priceRules.priceListId,
        to: r.priceLists.id,
        where: notDeleted,
      }),
    },
    prices: {
      priceList: r.one.priceLists({
        from: r.prices.priceListId,
        to: r.priceLists.id,
        where: notDeleted,
      }),
      variant: r.one.variants({ from: r.prices.variantId, to: r.variants.id }),
      priceHistories: r.many.priceHistories({ from: r.prices.id, to: r.priceHistories.priceId }),
    },
    productCategories: {
      category: r.one.categories({ from: r.productCategories.categoryId, to: r.categories.id }),
      product: r.one.products({ from: r.productCategories.productId, to: r.products.id }),
    },
    productCollections: {
      collection: r.one.collections({
        from: r.productCollections.collectionId,
        to: r.collections.id,
      }),
      product: r.one.products({ from: r.productCollections.productId, to: r.products.id }),
    },
    productMarketAvailabilities: {
      market: r.one.markets({ from: r.productMarketAvailabilities.marketId, to: r.markets.id }),
      product: r.one.products({
        from: r.productMarketAvailabilities.productId,
        to: r.products.id,
        where: notDeleted,
      }),
    },
    productOptionTypes: {
      optionType: r.one.optionTypes({
        from: r.productOptionTypes.optionTypeId,
        to: r.optionTypes.id,
      }),
      product: r.one.products({
        from: r.productOptionTypes.productId,
        to: r.products.id,
        where: notDeleted,
      }),
    },
    productPublications: {
      channel: r.one.channels({ from: r.productPublications.channelId, to: r.channels.id }),
      product: r.one.products({
        from: r.productPublications.productId,
        to: r.products.id,
        where: notDeleted,
      }),
    },
    productSubmissions: {
      product: r.one.products({
        from: r.productSubmissions.productId,
        to: r.products.id,
        where: notDeleted,
      }),
      reviewedBy: r.one.adminUsers({
        from: r.productSubmissions.reviewedById,
        to: r.adminUsers.id,
      }),
      submittedBy: r.one.adminUsers({
        from: r.productSubmissions.submittedById,
        to: r.adminUsers.id,
      }),
    },
    productTranslations: {
      product: r.one.products({
        from: r.productTranslations.productId,
        to: r.products.id,
        where: notDeleted,
      }),
    },
    productTypeCategories: {
      category: r.one.categories({ from: r.productTypeCategories.categoryId, to: r.categories.id }),
      productType: r.one.productTypes({
        from: r.productTypeCategories.productTypeId,
        to: r.productTypes.id,
      }),
    },
    productTypeCustomFieldDefinitions: {
      customFieldDefinition: r.one.customFieldDefinitions({
        from: r.productTypeCustomFieldDefinitions.customFieldDefinitionId,
        to: r.customFieldDefinitions.id,
      }),
      productType: r.one.productTypes({
        from: r.productTypeCustomFieldDefinitions.productTypeId,
        to: r.productTypes.id,
      }),
    },
    productTypeTranslations: {
      productType: r.one.productTypes({
        from: r.productTypeTranslations.productTypeId,
        to: r.productTypes.id,
      }),
    },
    productTypes: {
      deliveryProfile: r.one.deliveryProfiles({
        from: r.productTypes.deliveryProfileId,
        to: r.deliveryProfiles.id,
      }),
      store: r.one.stores({ from: r.productTypes.storeId, to: r.stores.id, where: notDeleted }),
      categories: r.many.categories({
        from: r.productTypes.id.through(r.productTypeCategories.productTypeId),
        to: r.categories.id.through(r.productTypeCategories.categoryId),
      }),
      customFieldDefinitions: r.many.customFieldDefinitions({
        from: r.productTypes.id.through(r.productTypeCustomFieldDefinitions.productTypeId),
        to: r.customFieldDefinitions.id.through(
          r.productTypeCustomFieldDefinitions.customFieldDefinitionId,
        ),
      }),
      optionTypeProductTypes: r.many.optionTypeProductTypes({
        from: r.productTypes.id,
        to: r.optionTypeProductTypes.productTypeId,
      }),
      optionTypes: r.many.optionTypes({
        from: r.productTypes.id.through(r.optionTypeProductTypes.productTypeId),
        to: r.optionTypes.id.through(r.optionTypeProductTypes.optionTypeId),
      }),
      productTypeCategories: r.many.productTypeCategories({
        from: r.productTypes.id,
        to: r.productTypeCategories.productTypeId,
      }),
      productTypeCustomFieldDefinitions: r.many.productTypeCustomFieldDefinitions({
        from: r.productTypes.id,
        to: r.productTypeCustomFieldDefinitions.productTypeId,
      }),
      products: r.many.products({
        from: r.productTypes.id,
        to: r.products.productTypeId,
        where: notDeleted,
      }),
      translations: r.many.productTypeTranslations({
        from: r.productTypes.id,
        to: r.productTypeTranslations.productTypeId,
      }),
      customFields: r.many.customFields({
        from: r.productTypes.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'product_type' },
      }),
    },
    products: {
      defaultVariant: r.one.variants({
        from: r.products.defaultVariantId,
        to: r.variants.id,
        where: notDeleted,
      }),
      deliveryProfile: r.one.deliveryProfiles({
        from: r.products.deliveryProfileId,
        to: r.deliveryProfiles.id,
      }),
      primaryMedia: r.one.media({ from: r.products.primaryMediaId, to: r.media.id }),
      productType: r.one.productTypes({ from: r.products.productTypeId, to: r.productTypes.id }),
      seller: r.one.sellers({ from: r.products.sellerId, to: r.sellers.id, where: notDeleted }),
      store: r.one.stores({ from: r.products.storeId, to: r.stores.id, where: notDeleted }),
      taxCategory: r.one.taxCategories({
        from: r.products.taxCategoryId,
        to: r.taxCategories.id,
        where: notDeleted,
      }),
      catalogProducts: r.many.catalogProducts({
        from: r.products.id,
        to: r.catalogProducts.productId,
      }),
      collectionExclusions: r.many.collectionExclusions({
        from: r.products.id,
        to: r.collectionExclusions.productId,
      }),
      deliveryMethodRuleProducts: r.many.deliveryMethodRuleProducts({
        from: r.products.id,
        to: r.deliveryMethodRuleProducts.productId,
      }),
      marketAvailabilityEntries: r.many.productMarketAvailabilities({
        from: r.products.id,
        to: r.productMarketAvailabilities.productId,
      }),
      media: r.many.media({
        from: r.products.id,
        to: r.media.viewableId,
        where: { viewableType: 'product' },
      }),
      optionTypes: r.many.optionTypes({
        from: r.products.id.through(r.productOptionTypes.productId),
        to: r.optionTypes.id.through(r.productOptionTypes.optionTypeId),
      }),
      productCategories: r.many.productCategories({
        from: r.products.id,
        to: r.productCategories.productId,
      }),
      productCollections: r.many.productCollections({
        from: r.products.id,
        to: r.productCollections.productId,
      }),
      productOptionTypes: r.many.productOptionTypes({
        from: r.products.id,
        to: r.productOptionTypes.productId,
      }),
      productPromotionRules: r.many.productPromotionRules({
        from: r.products.id,
        to: r.productPromotionRules.productId,
      }),
      productPublications: r.many.productPublications({
        from: r.products.id,
        to: r.productPublications.productId,
      }),
      promotionRules: r.many.promotionRules({
        from: r.products.id.through(r.productPromotionRules.productId),
        to: r.promotionRules.id.through(r.productPromotionRules.promotionRuleId),
      }),
      submissions: r.many.productSubmissions({
        from: r.products.id,
        to: r.productSubmissions.productId,
      }),
      translations: r.many.productTranslations({
        from: r.products.id,
        to: r.productTranslations.productId,
      }),
      variants: r.many.variants({
        from: r.products.id,
        to: r.variants.productId,
        where: notDeleted,
      }),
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
      cartonPackageType: r.one.packageTypes({
        from: r.variants.cartonPackageTypeId,
        to: r.packageTypes.id,
      }),
      deliveryProfile: r.one.deliveryProfiles({
        from: r.variants.deliveryProfileId,
        to: r.deliveryProfiles.id,
      }),
      primaryMedia: r.one.media({ from: r.variants.primaryMediaId, to: r.media.id }),
      /** Also when it was deleted since. */
      product: r.one.products({ from: r.variants.productId, to: r.products.id }),
      seller: r.one.sellers({ from: r.variants.sellerId, to: r.sellers.id, where: notDeleted }),
      taxCategory: r.one.taxCategories({
        from: r.variants.taxCategoryId,
        to: r.taxCategories.id,
        where: notDeleted,
      }),
      /** The product's media that show the variant. */
      associatedMedia: r.many.media({
        from: r.variants.id.through(r.variantMedia.variantId),
        to: r.media.id.through(r.variantMedia.mediaId),
      }),
      catalogQuantityRules: r.many.catalogQuantityRules({
        from: r.variants.id,
        to: r.catalogQuantityRules.variantId,
      }),
      digitalAssets: r.many.digitalAssets({ from: r.variants.id, to: r.digitalAssets.variantId }),
      fulfillmentItems: r.many.fulfillmentItems({
        from: r.variants.id,
        to: r.fulfillmentItems.variantId,
      }),
      /** Media that belong to the variant itself. */
      images: r.many.media({
        from: r.variants.id,
        to: r.media.viewableId,
        where: { viewableType: 'variant' },
      }),
      lineItems: r.many.lineItems({ from: r.variants.id, to: r.lineItems.variantId }),
      optionValueVariants: r.many.optionValueVariants({
        from: r.variants.id,
        to: r.optionValueVariants.variantId,
      }),
      optionValues: r.many.optionValues({
        from: r.variants.id.through(r.optionValueVariants.variantId),
        to: r.optionValues.id.through(r.optionValueVariants.optionValueId),
      }),
      prices: r.many.prices({ from: r.variants.id, to: r.prices.variantId, where: notDeleted }),
      stockLevels: r.many.stockLevels({
        from: r.variants.id,
        to: r.stockLevels.variantId,
        where: notDeleted,
      }),
      variantMedia: r.many.variantMedia({ from: r.variants.id, to: r.variantMedia.variantId }),
      wishlistItems: r.many.wishlistItems({ from: r.variants.id, to: r.wishlistItems.variantId }),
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
    wishlistItems: {
      variant: r.one.variants({
        from: r.wishlistItems.variantId,
        to: r.variants.id,
        where: notDeleted,
      }),
      wishlist: r.one.wishlists({ from: r.wishlistItems.wishlistId, to: r.wishlists.id }),
    },
    wishlists: {
      customer: r.one.customers({ from: r.wishlists.customerId, to: r.customers.id }),
      store: r.one.stores({ from: r.wishlists.storeId, to: r.stores.id, where: notDeleted }),
      wishlistItems: r.many.wishlistItems({ from: r.wishlists.id, to: r.wishlistItems.wishlistId }),
    },
  }))
