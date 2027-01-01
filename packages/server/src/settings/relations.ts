import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const settingsRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    businessEntities: {
      address: r.one.addresses({ from: r.businessEntities.addressId, to: r.addresses.id }),
      store: r.one.stores({ from: r.businessEntities.storeId, to: r.stores.id, where: notDeleted }),
      issuedInvoices: r.many.invoices({
        from: r.businessEntities.id,
        to: r.invoices.issuerId,
        where: { issuerType: 'business_entity' },
      }),
      markets: r.many.markets({
        from: r.businessEntities.id,
        to: r.markets.businessEntityId,
        where: notDeleted,
      }),
      taxIdentifiers: r.many.taxIdentifiers({
        from: r.businessEntities.id,
        to: r.taxIdentifiers.ownerId,
        where: { ownerType: 'business_entity' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.businessEntities.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'business_entity' },
      }),
    },
    channelStockLocations: {
      channel: r.one.channels({ from: r.channelStockLocations.channelId, to: r.channels.id }),
      stockLocation: r.one.stockLocations({
        from: r.channelStockLocations.stockLocationId,
        to: r.stockLocations.id,
        where: notDeleted,
      }),
    },
    channels: {
      defaultCatalog: r.one.catalogs({
        from: r.channels.defaultCatalogId,
        to: r.catalogs.id,
        where: notDeleted,
      }),
      store: r.one.stores({ from: r.channels.storeId, to: r.stores.id, where: notDeleted }),
      apiKeys: r.many.apiKeys({ from: r.channels.id, to: r.apiKeys.channelId }),
      categoryPublications: r.many.categoryPublications({
        from: r.channels.id,
        to: r.categoryPublications.channelId,
      }),
      channelStockLocations: r.many.channelStockLocations({
        from: r.channels.id,
        to: r.channelStockLocations.channelId,
      }),
      collectionPublications: r.many.collectionPublications({
        from: r.channels.id,
        to: r.collectionPublications.channelId,
      }),
      orderRoutingRules: r.many.orderRoutingRules({
        from: r.channels.id,
        to: r.orderRoutingRules.channelId,
      }),
      orders: r.many.orders({ from: r.channels.id, to: r.orders.channelId }),
      publications: r.many.productPublications({
        from: r.channels.id,
        to: r.productPublications.channelId,
      }),
      stockLocations: r.many.stockLocations({
        from: r.channels.id.through(r.channelStockLocations.channelId),
        to: r.stockLocations.id.through(r.channelStockLocations.stockLocationId),
        where: notDeleted,
      }),
    },
    emailTemplateDrafts: {
      store: r.one.stores({
        from: r.emailTemplateDrafts.storeId,
        to: r.stores.id,
        where: notDeleted,
      }),
      updatedByAdminUser: whenType(
        r.one.adminUsers({ from: r.emailTemplateDrafts.updatedById, to: r.adminUsers.id }),
        { updatedByType: 'admin_user' },
      ),
      updatedByApiKey: whenType(
        r.one.apiKeys({ from: r.emailTemplateDrafts.updatedById, to: r.apiKeys.id }),
        { updatedByType: 'api_key' },
      ),
    },
    emailTemplateRevisions: {
      emailTemplate: r.one.emailTemplates({
        from: r.emailTemplateRevisions.emailTemplateId,
        to: r.emailTemplates.id,
      }),
      publishedByAdminUser: whenType(
        r.one.adminUsers({ from: r.emailTemplateRevisions.publishedById, to: r.adminUsers.id }),
        { publishedByType: 'admin_user' },
      ),
      publishedByApiKey: whenType(
        r.one.apiKeys({ from: r.emailTemplateRevisions.publishedById, to: r.apiKeys.id }),
        { publishedByType: 'api_key' },
      ),
    },
    emailTemplates: {
      publishedByAdminUser: whenType(
        r.one.adminUsers({ from: r.emailTemplates.publishedById, to: r.adminUsers.id }),
        { publishedByType: 'admin_user' },
      ),
      publishedByApiKey: whenType(
        r.one.apiKeys({ from: r.emailTemplates.publishedById, to: r.apiKeys.id }),
        { publishedByType: 'api_key' },
      ),
      revertedByAdminUser: whenType(
        r.one.adminUsers({ from: r.emailTemplates.revertedById, to: r.adminUsers.id }),
        { revertedByType: 'admin_user' },
      ),
      revertedByApiKey: whenType(
        r.one.apiKeys({ from: r.emailTemplates.revertedById, to: r.apiKeys.id }),
        { revertedByType: 'api_key' },
      ),
      store: r.one.stores({ from: r.emailTemplates.storeId, to: r.stores.id, where: notDeleted }),
      revisions: r.many.emailTemplateRevisions({
        from: r.emailTemplates.id,
        to: r.emailTemplateRevisions.emailTemplateId,
      }),
    },
    marketCountries: {
      market: r.one.markets({
        from: r.marketCountries.marketId,
        to: r.markets.id,
        where: notDeleted,
      }),
    },
    markets: {
      businessEntity: r.one.businessEntities({
        from: r.markets.businessEntityId,
        to: r.businessEntities.id,
      }),
      store: r.one.stores({ from: r.markets.storeId, to: r.stores.id, where: notDeleted }),
      dataFeedFiles: r.many.dataFeedFiles({ from: r.markets.id, to: r.dataFeedFiles.marketId }),
      dataFeeds: r.many.dataFeeds({ from: r.markets.id, to: r.dataFeeds.marketId }),
      draftOrders: r.many.orders({
        from: r.markets.id,
        to: r.orders.marketId,
        where: { status: 'draft' },
      }),
      marketCountries: r.many.marketCountries({
        from: r.markets.id,
        to: r.marketCountries.marketId,
      }),
      orders: r.many.orders({ from: r.markets.id, to: r.orders.marketId }),
    },
    policies: {
      ownerSeller: whenType(r.one.sellers({ from: r.policies.ownerId, to: r.sellers.id }), {
        ownerType: 'seller',
      }),
      ownerStore: whenType(r.one.stores({ from: r.policies.ownerId, to: r.stores.id }), {
        ownerType: 'store',
      }),
      translations: r.many.policyTranslations({
        from: r.policies.id,
        to: r.policyTranslations.policyId,
      }),
    },
    policyTranslations: {
      policy: r.one.policies({ from: r.policyTranslations.policyId, to: r.policies.id }),
    },
    savedReports: {
      store: r.one.stores({ from: r.savedReports.storeId, to: r.stores.id, where: notDeleted }),
      user: r.one.adminUsers({ from: r.savedReports.userId, to: r.adminUsers.id }),
    },
    storeTranslations: {
      store: r.one.stores({
        from: r.storeTranslations.storeId,
        to: r.stores.id,
        where: notDeleted,
      }),
    },
    stores: {
      allowedOrigins: r.many.allowedOrigins({ from: r.stores.id, to: r.allowedOrigins.storeId }),
      apiKeys: r.many.apiKeys({ from: r.stores.id, to: r.apiKeys.storeId }),
      businessEntities: r.many.businessEntities({
        from: r.stores.id,
        to: r.businessEntities.storeId,
      }),
      carts: r.many.carts({ from: r.stores.id, to: r.carts.storeId }),
      catalogs: r.many.catalogs({ from: r.stores.id, to: r.catalogs.storeId, where: notDeleted }),
      categories: r.many.categories({ from: r.stores.id, to: r.categories.storeId }),
      channels: r.many.channels({ from: r.stores.id, to: r.channels.storeId }),
      claimReasons: r.many.claimReasons({ from: r.stores.id, to: r.claimReasons.storeId }),
      claims: r.many.claims({ from: r.stores.id, to: r.claims.storeId }),
      collections: r.many.collections({ from: r.stores.id, to: r.collections.storeId }),
      commissionRates: r.many.commissionRates({
        from: r.stores.id,
        to: r.commissionRates.storeId,
        where: notDeleted,
      }),
      companies: r.many.companies({ from: r.stores.id, to: r.companies.storeId }),
      customFieldDefinitions: r.many.customFieldDefinitions({
        from: r.stores.id,
        to: r.customFieldDefinitions.storeId,
      }),
      customerGroups: r.many.customerGroups({
        from: r.stores.id,
        to: r.customerGroups.storeId,
        where: notDeleted,
      }),
      customers: r.many.customers({ from: r.stores.id, to: r.customers.storeId }),
      dataFeeds: r.many.dataFeeds({ from: r.stores.id, to: r.dataFeeds.storeId }),
      defaultBusinessEntity: r.one.businessEntities({
        from: r.stores.id,
        to: r.businessEntities.storeId,
        where: { default: true },
      }),
      defaultChannel: r.one.channels({
        from: r.stores.id,
        to: r.channels.storeId,
        where: { default: true },
      }),
      defaultMarket: r.one.markets({
        from: r.stores.id,
        to: r.markets.storeId,
        where: { default: true, ...notDeleted },
      }),
      defaultPackageType: r.one.packageTypes({
        from: r.stores.id,
        to: r.packageTypes.storeId,
        where: { default: true, sellerId: { isNull: true } },
      }),
      deliveries: r.many.deliveries({ from: r.stores.id, to: r.deliveries.storeId }),
      deliveryMethods: r.many.deliveryMethods({
        from: r.stores.id,
        to: r.deliveryMethods.storeId,
        where: notDeleted,
      }),
      deliveryProfiles: r.many.deliveryProfiles({
        from: r.stores.id,
        to: r.deliveryProfiles.storeId,
      }),
      deliveryZones: r.many.deliveryZones({ from: r.stores.id, to: r.deliveryZones.storeId }),
      emailTemplateDrafts: r.many.emailTemplateDrafts({
        from: r.stores.id,
        to: r.emailTemplateDrafts.storeId,
      }),
      emailTemplates: r.many.emailTemplates({ from: r.stores.id, to: r.emailTemplates.storeId }),
      exchanges: r.many.exchanges({ from: r.stores.id, to: r.exchanges.storeId }),
      exports: r.many.exports({ from: r.stores.id, to: r.exports.storeId }),
      giftCards: r.many.giftCards({ from: r.stores.id, to: r.giftCards.storeId }),
      integrations: r.many.integrations({ from: r.stores.id, to: r.integrations.storeId }),
      invitations: r.many.invitations({
        from: r.stores.id,
        to: r.invitations.resourceId,
        where: { resourceType: 'store', ...notDeleted },
      }),
      invoiceRequests: r.many.invoiceRequests({ from: r.stores.id, to: r.invoiceRequests.storeId }),
      invoices: r.many.invoices({ from: r.stores.id, to: r.invoices.storeId }),
      markets: r.many.markets({ from: r.stores.id, to: r.markets.storeId, where: notDeleted }),
      media: r.many.media({ from: r.stores.id, to: r.media.storeId }),
      optionTypes: r.many.optionTypes({ from: r.stores.id, to: r.optionTypes.storeId }),
      orderCancellationReasons: r.many.orderCancellationReasons({
        from: r.stores.id,
        to: r.orderCancellationReasons.storeId,
      }),
      orderDocuments: r.many.orderDocuments({ from: r.stores.id, to: r.orderDocuments.storeId }),
      orderGroups: r.many.orderGroups({ from: r.stores.id, to: r.orderGroups.storeId }),
      orders: r.many.orders({ from: r.stores.id, to: r.orders.storeId }),
      packageTypes: r.many.packageTypes({ from: r.stores.id, to: r.packageTypes.storeId }),
      paymentMethods: r.many.paymentMethods({
        from: r.stores.id,
        to: r.paymentMethods.storeId,
        where: notDeleted,
      }),
      policies: r.many.policies({
        from: r.stores.id,
        to: r.policies.ownerId,
        where: { ownerType: 'store' },
      }),
      priceLists: r.many.priceLists({
        from: r.stores.id,
        to: r.priceLists.storeId,
        where: notDeleted,
      }),
      productTypes: r.many.productTypes({ from: r.stores.id, to: r.productTypes.storeId }),
      products: r.many.products({ from: r.stores.id, to: r.products.storeId, where: notDeleted }),
      promotions: r.many.promotions({ from: r.stores.id, to: r.promotions.storeId }),
      purchaseOrders: r.many.purchaseOrders({ from: r.stores.id, to: r.purchaseOrders.storeId }),
      refundReasons: r.many.refundReasons({ from: r.stores.id, to: r.refundReasons.storeId }),
      returnReasons: r.many.returnReasons({ from: r.stores.id, to: r.returnReasons.storeId }),
      returns: r.many.returns({ from: r.stores.id, to: r.returns.storeId }),
      roles: r.many.roles({
        from: r.stores.id,
        to: r.roles.resourceId,
        where: { resourceType: 'store' },
      }),
      savedReports: r.many.savedReports({ from: r.stores.id, to: r.savedReports.storeId }),
      sellerRequirements: r.many.sellerRequirements({
        from: r.stores.id,
        to: r.sellerRequirements.storeId,
      }),
      sellers: r.many.sellers({ from: r.stores.id, to: r.sellers.storeId, where: notDeleted }),
      shippingLabels: r.many.shippingLabels({ from: r.stores.id, to: r.shippingLabels.storeId }),
      stockLocations: r.many.stockLocations({
        from: r.stores.id,
        to: r.stockLocations.storeId,
        where: notDeleted,
      }),
      stockTransfers: r.many.stockTransfers({
        from: r.stores.id,
        to: r.stockTransfers.storeId,
        where: notDeleted,
      }),
      storeCredits: r.many.storeCredits({
        from: r.stores.id,
        to: r.storeCredits.storeId,
        where: notDeleted,
      }),
      suppliers: r.many.suppliers({
        from: r.stores.id,
        to: r.suppliers.storeId,
        where: notDeleted,
      }),
      taxCategories: r.many.taxCategories({
        from: r.stores.id,
        to: r.taxCategories.storeId,
        where: notDeleted,
      }),
      taxExemptionReasons: r.many.taxExemptionReasons({
        from: r.stores.id,
        to: r.taxExemptionReasons.storeId,
      }),
      taxRates: r.many.taxRates({ from: r.stores.id, to: r.taxRates.storeId, where: notDeleted }),
      translations: r.many.storeTranslations({
        from: r.stores.id,
        to: r.storeTranslations.storeId,
      }),
      webhookEndpoints: r.many.webhookEndpoints({
        from: r.stores.id,
        to: r.webhookEndpoints.storeId,
        where: notDeleted,
      }),
      wishlists: r.many.wishlists({ from: r.stores.id, to: r.wishlists.storeId }),
      customFields: r.many.customFields({
        from: r.stores.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'store' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.stores.id,
        to: r.externalReferences.storeId,
      }),
      files: r.many.files({
        from: r.stores.id,
        to: r.files.resourceId,
        where: { resourceType: 'store' },
      }),
    },
    taxCategories: {
      store: r.one.stores({ from: r.taxCategories.storeId, to: r.stores.id, where: notDeleted }),
      products: r.many.products({
        from: r.taxCategories.id,
        to: r.products.taxCategoryId,
        where: notDeleted,
      }),
      taxRates: r.many.taxRates({
        from: r.taxCategories.id,
        to: r.taxRates.taxCategoryId,
        where: notDeleted,
      }),
      variants: r.many.variants({
        from: r.taxCategories.id,
        to: r.variants.taxCategoryId,
        where: notDeleted,
      }),
    },
    taxRates: {
      store: r.one.stores({ from: r.taxRates.storeId, to: r.stores.id, where: notDeleted }),
      taxCategory: r.one.taxCategories({
        from: r.taxRates.taxCategoryId,
        to: r.taxCategories.id,
        where: notDeleted,
      }),
      taxLines: r.many.taxLines({ from: r.taxRates.id, to: r.taxLines.taxRateId }),
      customFields: r.many.customFields({
        from: r.taxRates.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'tax_rate' },
      }),
    },
  }))
