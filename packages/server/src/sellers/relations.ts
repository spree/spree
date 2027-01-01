import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'

export const sellersRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    commissionLines: {
      commissionRate: r.one.commissionRates({
        from: r.commissionLines.commissionRateId,
        to: r.commissionRates.id,
        where: notDeleted,
      }),
      fulfillment: r.one.fulfillments({
        from: r.commissionLines.fulfillmentId,
        to: r.fulfillments.id,
      }),
      lineItem: r.one.lineItems({ from: r.commissionLines.lineItemId, to: r.lineItems.id }),
      order: r.one.orders({ from: r.commissionLines.orderId, to: r.orders.id }),
      seller: r.one.sellers({
        from: r.commissionLines.sellerId,
        to: r.sellers.id,
        where: notDeleted,
      }),
    },
    commissionRateValues: {
      commissionRate: r.one.commissionRates({
        from: r.commissionRateValues.commissionRateId,
        to: r.commissionRates.id,
        where: notDeleted,
      }),
    },
    commissionRates: {
      store: r.one.stores({ from: r.commissionRates.storeId, to: r.stores.id, where: notDeleted }),
      commissionLines: r.many.commissionLines({
        from: r.commissionRates.id,
        to: r.commissionLines.commissionRateId,
      }),
      commissionRateValues: r.many.commissionRateValues({
        from: r.commissionRates.id,
        to: r.commissionRateValues.commissionRateId,
        where: notDeleted,
      }),
      commissionRules: r.many.commissionRules({
        from: r.commissionRates.id,
        to: r.commissionRules.commissionRateId,
        where: notDeleted,
      }),
    },
    commissionRuleProducts: {
      commissionRule: r.one.commissionRules({
        from: r.commissionRuleProducts.commissionRuleId,
        to: r.commissionRules.id,
        where: notDeleted,
      }),
      product: r.one.products({
        from: r.commissionRuleProducts.productId,
        to: r.products.id,
        where: notDeleted,
      }),
    },
    commissionRules: {
      commissionRate: r.one.commissionRates({
        from: r.commissionRules.commissionRateId,
        to: r.commissionRates.id,
        where: notDeleted,
      }),
      commissionRuleProducts: r.many.commissionRuleProducts({
        from: r.commissionRules.id,
        to: r.commissionRuleProducts.commissionRuleId,
        where: notDeleted,
      }),
    },
    sellerPayouts: {
      seller: r.one.sellers({
        from: r.sellerPayouts.sellerId,
        to: r.sellers.id,
        where: notDeleted,
      }),
      store: r.one.stores({ from: r.sellerPayouts.storeId, to: r.stores.id, where: notDeleted }),
      invoices: r.many.invoices({ from: r.sellerPayouts.id, to: r.invoices.sellerPayoutId }),
      transfers: r.many.sellerTransfers({
        from: r.sellerPayouts.id,
        to: r.sellerTransfers.payoutId,
      }),
    },
    sellerRequirementCustomFields: {
      customFieldDefinition: r.one.customFieldDefinitions({
        from: r.sellerRequirementCustomFields.customFieldDefinitionId,
        to: r.customFieldDefinitions.id,
      }),
      sellerRequirement: r.one.sellerRequirements({
        from: r.sellerRequirementCustomFields.sellerRequirementId,
        to: r.sellerRequirements.id,
      }),
    },
    sellerRequirementSubmissions: {
      requirement: r.one.sellerRequirements({
        from: r.sellerRequirementSubmissions.sellerRequirementId,
        to: r.sellerRequirements.id,
      }),
      reviewedBy: r.one.adminUsers({
        from: r.sellerRequirementSubmissions.reviewedById,
        to: r.adminUsers.id,
      }),
      seller: r.one.sellers({
        from: r.sellerRequirementSubmissions.sellerId,
        to: r.sellers.id,
        where: notDeleted,
      }),
      submittedBy: r.one.adminUsers({
        from: r.sellerRequirementSubmissions.submittedById,
        to: r.adminUsers.id,
      }),
      files: r.many.files({
        from: r.sellerRequirementSubmissions.id,
        to: r.files.resourceId,
        where: { resourceType: 'seller_requirement_submission' },
      }),
    },
    sellerRequirements: {
      store: r.one.stores({
        from: r.sellerRequirements.storeId,
        to: r.stores.id,
        where: notDeleted,
      }),
      customFieldDefinitions: r.many.customFieldDefinitions({
        from: r.sellerRequirements.id.through(r.sellerRequirementCustomFields.sellerRequirementId),
        to: r.customFieldDefinitions.id.through(
          r.sellerRequirementCustomFields.customFieldDefinitionId,
        ),
      }),
      sellerRequirementCustomFields: r.many.sellerRequirementCustomFields({
        from: r.sellerRequirements.id,
        to: r.sellerRequirementCustomFields.sellerRequirementId,
      }),
      submissions: r.many.sellerRequirementSubmissions({
        from: r.sellerRequirements.id,
        to: r.sellerRequirementSubmissions.sellerRequirementId,
      }),
    },
    sellerTransfers: {
      order: r.one.orders({ from: r.sellerTransfers.orderId, to: r.orders.id }),
      payout: r.one.sellerPayouts({ from: r.sellerTransfers.payoutId, to: r.sellerPayouts.id }),
      refund: r.one.refunds({ from: r.sellerTransfers.refundId, to: r.refunds.id }),
      reversedFrom: r.one.sellerTransfers({
        from: r.sellerTransfers.reversedFromId,
        to: r.sellerTransfers.id,
      }),
      seller: r.one.sellers({
        from: r.sellerTransfers.sellerId,
        to: r.sellers.id,
        where: notDeleted,
      }),
      store: r.one.stores({ from: r.sellerTransfers.storeId, to: r.stores.id, where: notDeleted }),
      storeCredit: r.one.storeCredits({
        from: r.sellerTransfers.storeCreditId,
        to: r.storeCredits.id,
        where: notDeleted,
      }),
      reversals: r.many.sellerTransfers({
        from: r.sellerTransfers.id,
        to: r.sellerTransfers.reversedFromId,
      }),
    },
    sellerTranslations: {
      seller: r.one.sellers({
        from: r.sellerTranslations.sellerId,
        to: r.sellers.id,
        where: notDeleted,
      }),
    },
    sellers: {
      billingAddress: r.one.addresses({ from: r.sellers.billingAddressId, to: r.addresses.id }),
      store: r.one.stores({ from: r.sellers.storeId, to: r.stores.id, where: notDeleted }),
      commissionLines: r.many.commissionLines({
        from: r.sellers.id,
        to: r.commissionLines.sellerId,
      }),
      defaultPackageType: r.one.packageTypes({
        from: r.sellers.id,
        to: r.packageTypes.sellerId,
        where: { default: true },
      }),
      deliveryMethods: r.many.deliveryMethods({
        from: r.sellers.id,
        to: r.deliveryMethods.sellerId,
        where: notDeleted,
      }),
      exports: r.many.exports({ from: r.sellers.id, to: r.exports.sellerId }),
      invitations: r.many.invitations({
        from: r.sellers.id,
        to: r.invitations.resourceId,
        where: { resourceType: 'seller', ...notDeleted },
      }),
      issuedInvoices: r.many.invoices({
        from: r.sellers.id,
        to: r.invoices.issuerId,
        where: { issuerType: 'seller' },
      }),
      orders: r.many.orders({ from: r.sellers.id, to: r.orders.sellerId }),
      packageTypes: r.many.packageTypes({ from: r.sellers.id, to: r.packageTypes.sellerId }),
      policies: r.many.policies({
        from: r.sellers.id,
        to: r.policies.ownerId,
        where: { ownerType: 'seller' },
      }),
      products: r.many.products({ from: r.sellers.id, to: r.products.sellerId, where: notDeleted }),
      requirementSubmissions: r.many.sellerRequirementSubmissions({
        from: r.sellers.id,
        to: r.sellerRequirementSubmissions.sellerId,
      }),
      roles: r.many.roles({
        from: r.sellers.id,
        to: r.roles.resourceId,
        where: { resourceType: 'seller' },
      }),
      sellerPayouts: r.many.sellerPayouts({ from: r.sellers.id, to: r.sellerPayouts.sellerId }),
      sellerTransfers: r.many.sellerTransfers({
        from: r.sellers.id,
        to: r.sellerTransfers.sellerId,
      }),
      stockLocations: r.many.stockLocations({
        from: r.sellers.id,
        to: r.stockLocations.sellerId,
        where: notDeleted,
      }),
      taxIdentifiers: r.many.taxIdentifiers({
        from: r.sellers.id,
        to: r.taxIdentifiers.ownerId,
        where: { ownerType: 'seller' },
      }),
      translations: r.many.sellerTranslations({
        from: r.sellers.id,
        to: r.sellerTranslations.sellerId,
      }),
      variants: r.many.variants({ from: r.sellers.id, to: r.variants.sellerId, where: notDeleted }),
      customFields: r.many.customFields({
        from: r.sellers.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'seller' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.sellers.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'seller' },
      }),
      files: r.many.files({
        from: r.sellers.id,
        to: r.files.resourceId,
        where: { resourceType: 'seller' },
      }),
    },
  }))
