import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const ordersRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    activities: {
      actorAdminUser: whenType(
        r.one.adminUsers({ from: r.activities.actorId, to: r.adminUsers.id }),
        { actorType: 'admin_user' },
      ),
      actorApiKey: whenType(r.one.apiKeys({ from: r.activities.actorId, to: r.apiKeys.id }), {
        actorType: 'api_key',
      }),
      orderChange: r.one.orderChanges({ from: r.activities.orderChangeId, to: r.orderChanges.id }),
      subjectCustomer: whenType(
        r.one.customers({ from: r.activities.subjectId, to: r.customers.id }),
        { subjectType: 'customer' },
      ),
      subjectOrder: whenType(r.one.orders({ from: r.activities.subjectId, to: r.orders.id }), {
        subjectType: 'order',
      }),
    },
    carts: {
      billAddress: r.one.addresses({ from: r.carts.billAddressId, to: r.addresses.id }),
      channel: r.one.channels({ from: r.carts.channelId, to: r.channels.id }),
      company: r.one.companies({ from: r.carts.companyId, to: r.companies.id }),
      customer: r.one.customers({ from: r.carts.customerId, to: r.customers.id }),
      giftCard: r.one.giftCards({ from: r.carts.giftCardId, to: r.giftCards.id }),
      market: r.one.markets({ from: r.carts.marketId, to: r.markets.id, where: notDeleted }),
      preferredStockLocation: r.one.stockLocations({
        from: r.carts.preferredStockLocationId,
        to: r.stockLocations.id,
        where: notDeleted,
      }),
      shipAddress: r.one.addresses({ from: r.carts.shipAddressId, to: r.addresses.id }),
      store: r.one.stores({ from: r.carts.storeId, to: r.stores.id, where: notDeleted }),
      discounts: r.many.discounts({ from: r.carts.id, to: r.discounts.cartId }),
      fees: r.many.fees({ from: r.carts.id, to: r.fees.cartId }),
      fulfillments: r.many.fulfillments({ from: r.carts.id, to: r.fulfillments.cartId }),
      lineItems: r.many.lineItems({ from: r.carts.id, to: r.lineItems.cartId }),
      order: r.one.orders({ from: r.carts.id, to: r.orders.cartId }),
      orderGroup: r.one.orderGroups({ from: r.carts.id, to: r.orderGroups.cartId }),
      orderPromotions: r.many.orderPromotions({ from: r.carts.id, to: r.orderPromotions.cartId }),
      paymentSessions: r.many.paymentSessions({
        from: r.carts.id,
        to: r.paymentSessions.cartId,
        where: notDeleted,
      }),
      payments: r.many.payments({ from: r.carts.id, to: r.payments.cartId }),
      stockReservations: r.many.stockReservations({
        from: r.carts.id,
        to: r.stockReservations.cartId,
      }),
      taxIdentifier: r.one.taxIdentifiers({
        from: r.carts.id,
        to: r.taxIdentifiers.ownerId,
        where: { ownerType: 'cart' },
      }),
      taxLines: r.many.taxLines({ from: r.carts.id, to: r.taxLines.cartId }),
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
    claimLineItems: {
      claim: r.one.claims({ from: r.claimLineItems.claimId, to: r.claims.id }),
      lineItem: r.one.lineItems({ from: r.claimLineItems.lineItemId, to: r.lineItems.id }),
      replacementVariant: r.one.variants({
        from: r.claimLineItems.replacementVariantId,
        to: r.variants.id,
      }),
      variant: r.one.variants({ from: r.claimLineItems.variantId, to: r.variants.id }),
      taxLines: r.many.taxLines({ from: r.claimLineItems.id, to: r.taxLines.claimLineItemId }),
      files: r.many.files({
        from: r.claimLineItems.id,
        to: r.files.resourceId,
        where: { resourceType: 'claim_line_item' },
      }),
    },
    claimReasons: {
      store: r.one.stores({ from: r.claimReasons.storeId, to: r.stores.id, where: notDeleted }),
      claims: r.many.claims({ from: r.claimReasons.id, to: r.claims.reasonId }),
    },
    claims: {
      createdByAdminUser: whenType(
        r.one.adminUsers({ from: r.claims.createdById, to: r.adminUsers.id }),
        { createdByType: 'admin_user' },
      ),
      createdByApiKey: whenType(r.one.apiKeys({ from: r.claims.createdById, to: r.apiKeys.id }), {
        createdByType: 'api_key',
      }),
      order: r.one.orders({ from: r.claims.orderId, to: r.orders.id }),
      reason: r.one.claimReasons({ from: r.claims.reasonId, to: r.claimReasons.id }),
      store: r.one.stores({ from: r.claims.storeId, to: r.stores.id, where: notDeleted }),
      claimLineItems: r.many.claimLineItems({ from: r.claims.id, to: r.claimLineItems.claimId }),
      orderChanges: r.many.orderChanges({ from: r.claims.id, to: r.orderChanges.claimId }),
      refunds: r.many.refunds({
        from: r.claims.id,
        to: r.refunds.originatorId,
        where: { originatorType: 'claim' },
      }),
      storeCredits: r.many.storeCredits({
        from: r.claims.id,
        to: r.storeCredits.originatorId,
        where: { originatorType: 'claim', ...notDeleted },
      }),
      customFields: r.many.customFields({
        from: r.claims.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'claim' },
      }),
    },
    discounts: {
      cart: r.one.carts({ from: r.discounts.cartId, to: r.carts.id }),
      fulfillment: r.one.fulfillments({ from: r.discounts.fulfillmentId, to: r.fulfillments.id }),
      lineItem: r.one.lineItems({ from: r.discounts.lineItemId, to: r.lineItems.id }),
      order: r.one.orders({ from: r.discounts.orderId, to: r.orders.id }),
      promotion: r.one.promotions({ from: r.discounts.promotionId, to: r.promotions.id }),
      promotionAction: r.one.promotionActions({
        from: r.discounts.promotionActionId,
        to: r.promotionActions.id,
        where: notDeleted,
      }),
    },
    exchangeLineItems: {
      exchange: r.one.exchanges({ from: r.exchangeLineItems.exchangeId, to: r.exchanges.id }),
      fulfillmentItem: r.one.fulfillmentItems({
        from: r.exchangeLineItems.fulfillmentItemId,
        to: r.fulfillmentItems.id,
      }),
      lineItem: r.one.lineItems({ from: r.exchangeLineItems.lineItemId, to: r.lineItems.id }),
      newVariant: r.one.variants({ from: r.exchangeLineItems.newVariantId, to: r.variants.id }),
      originalVariant: r.one.variants({
        from: r.exchangeLineItems.originalVariantId,
        to: r.variants.id,
      }),
      taxLines: r.many.taxLines({
        from: r.exchangeLineItems.id,
        to: r.taxLines.exchangeLineItemId,
      }),
    },
    exchanges: {
      createdByAdminUser: whenType(
        r.one.adminUsers({ from: r.exchanges.createdById, to: r.adminUsers.id }),
        { createdByType: 'admin_user' },
      ),
      createdByApiKey: whenType(
        r.one.apiKeys({ from: r.exchanges.createdById, to: r.apiKeys.id }),
        {
          createdByType: 'api_key',
        },
      ),
      order: r.one.orders({ from: r.exchanges.orderId, to: r.orders.id }),
      reason: r.one.returnReasons({ from: r.exchanges.reasonId, to: r.returnReasons.id }),
      stockLocation: r.one.stockLocations({
        from: r.exchanges.stockLocationId,
        to: r.stockLocations.id,
        where: notDeleted,
      }),
      store: r.one.stores({ from: r.exchanges.storeId, to: r.stores.id, where: notDeleted }),
      exchangeLineItems: r.many.exchangeLineItems({
        from: r.exchanges.id,
        to: r.exchangeLineItems.exchangeId,
      }),
      orderChanges: r.many.orderChanges({ from: r.exchanges.id, to: r.orderChanges.exchangeId }),
      refunds: r.many.refunds({
        from: r.exchanges.id,
        to: r.refunds.originatorId,
        where: { originatorType: 'exchange' },
      }),
      storeCredits: r.many.storeCredits({
        from: r.exchanges.id,
        to: r.storeCredits.originatorId,
        where: { originatorType: 'exchange', ...notDeleted },
      }),
      customFields: r.many.customFields({
        from: r.exchanges.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'exchange' },
      }),
    },
    fees: {
      cart: r.one.carts({ from: r.fees.cartId, to: r.carts.id }),
      fulfillment: r.one.fulfillments({ from: r.fees.fulfillmentId, to: r.fulfillments.id }),
      lineItem: r.one.lineItems({ from: r.fees.lineItemId, to: r.lineItems.id }),
      order: r.one.orders({ from: r.fees.orderId, to: r.orders.id }),
      taxLines: r.many.taxLines({ from: r.fees.id, to: r.taxLines.feeId }),
    },
    giftCardBatches: {
      createdBy: r.one.adminUsers({ from: r.giftCardBatches.createdById, to: r.adminUsers.id }),
      store: r.one.stores({ from: r.giftCardBatches.storeId, to: r.stores.id, where: notDeleted }),
      giftCards: r.many.giftCards({ from: r.giftCardBatches.id, to: r.giftCards.giftCardBatchId }),
    },
    giftCardRecipients: {
      lineItem: r.one.lineItems({ from: r.giftCardRecipients.lineItemId, to: r.lineItems.id }),
      store: r.one.stores({
        from: r.giftCardRecipients.storeId,
        to: r.stores.id,
        where: notDeleted,
      }),
    },
    giftCards: {
      batch: r.one.giftCardBatches({ from: r.giftCards.giftCardBatchId, to: r.giftCardBatches.id }),
      createdBy: r.one.adminUsers({ from: r.giftCards.createdById, to: r.adminUsers.id }),
      customer: r.one.customers({ from: r.giftCards.customerId, to: r.customers.id }),
      lineItem: r.one.lineItems({ from: r.giftCards.lineItemId, to: r.lineItems.id }),
      store: r.one.stores({ from: r.giftCards.storeId, to: r.stores.id, where: notDeleted }),
      carts: r.many.carts({ from: r.giftCards.id, to: r.carts.giftCardId }),
      orders: r.many.orders({ from: r.giftCards.id, to: r.orders.giftCardId }),
      storeCredits: r.many.storeCredits({
        from: r.giftCards.id,
        to: r.storeCredits.originatorId,
        where: { originatorType: 'gift_card', ...notDeleted },
      }),
      customFields: r.many.customFields({
        from: r.giftCards.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'gift_card' },
      }),
    },
    invoiceRequests: {
      billingAddress: r.one.addresses({
        from: r.invoiceRequests.billingAddressId,
        to: r.addresses.id,
      }),
      customer: r.one.customers({ from: r.invoiceRequests.customerId, to: r.customers.id }),
      invoice: r.one.invoices({ from: r.invoiceRequests.invoiceId, to: r.invoices.id }),
      order: r.one.orders({ from: r.invoiceRequests.orderId, to: r.orders.id }),
      store: r.one.stores({ from: r.invoiceRequests.storeId, to: r.stores.id, where: notDeleted }),
    },
    invoices: {
      issuerBusinessEntity: whenType(
        r.one.businessEntities({ from: r.invoices.issuerId, to: r.businessEntities.id }),
        { issuerType: 'business_entity' },
      ),
      issuerSeller: whenType(r.one.sellers({ from: r.invoices.issuerId, to: r.sellers.id }), {
        issuerType: 'seller',
      }),
      order: r.one.orders({ from: r.invoices.orderId, to: r.orders.id }),
      originalInvoice: r.one.invoices({ from: r.invoices.originalInvoiceId, to: r.invoices.id }),
      sellerPayout: r.one.sellerPayouts({
        from: r.invoices.sellerPayoutId,
        to: r.sellerPayouts.id,
      }),
      store: r.one.stores({ from: r.invoices.storeId, to: r.stores.id, where: notDeleted }),
      uploadedByAdminUser: whenType(
        r.one.adminUsers({ from: r.invoices.uploadedById, to: r.adminUsers.id }),
        { uploadedByType: 'admin_user' },
      ),
      uploadedByApiKey: whenType(
        r.one.apiKeys({ from: r.invoices.uploadedById, to: r.apiKeys.id }),
        {
          uploadedByType: 'api_key',
        },
      ),
      creditNotes: r.many.invoices({ from: r.invoices.id, to: r.invoices.originalInvoiceId }),
      invoiceRequest: r.one.invoiceRequests({
        from: r.invoices.id,
        to: r.invoiceRequests.invoiceId,
      }),
      externalReferences: r.many.externalReferences({
        from: r.invoices.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'invoice' },
      }),
      files: r.many.files({
        from: r.invoices.id,
        to: r.files.resourceId,
        where: { resourceType: 'invoice' },
      }),
    },
    lineItems: {
      cart: r.one.carts({ from: r.lineItems.cartId, to: r.carts.id }),
      order: r.one.orders({ from: r.lineItems.orderId, to: r.orders.id }),
      priceList: r.one.priceLists({ from: r.lineItems.priceListId, to: r.priceLists.id }),
      seller: r.one.sellers({ from: r.lineItems.sellerId, to: r.sellers.id, where: notDeleted }),
      taxCategory: r.one.taxCategories({ from: r.lineItems.taxCategoryId, to: r.taxCategories.id }),
      /** Also when it was deleted since. */
      variant: r.one.variants({ from: r.lineItems.variantId, to: r.variants.id }),
      digitalLinks: r.many.digitalLinks({ from: r.lineItems.id, to: r.digitalLinks.lineItemId }),
      discounts: r.many.discounts({ from: r.lineItems.id, to: r.discounts.lineItemId }),
      fees: r.many.fees({ from: r.lineItems.id, to: r.fees.lineItemId }),
      fulfillmentItems: r.many.fulfillmentItems({
        from: r.lineItems.id,
        to: r.fulfillmentItems.lineItemId,
      }),
      giftCardRecipient: r.one.giftCardRecipients({
        from: r.lineItems.id,
        to: r.giftCardRecipients.lineItemId,
      }),
      giftCards: r.many.giftCards({ from: r.lineItems.id, to: r.giftCards.lineItemId }),
      promotionDiscounts: r.many.discounts({
        from: r.lineItems.id,
        to: r.discounts.lineItemId,
        where: { kind: 'promotion' },
      }),
      stockReservations: r.many.stockReservations({
        from: r.lineItems.id,
        to: r.stockReservations.lineItemId,
      }),
      taxLines: r.many.taxLines({ from: r.lineItems.id, to: r.taxLines.lineItemId }),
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
    orderCancellationReasons: {
      store: r.one.stores({
        from: r.orderCancellationReasons.storeId,
        to: r.stores.id,
        where: notDeleted,
      }),
      orders: r.many.orders({ from: r.orderCancellationReasons.id, to: r.orders.cancelReasonId }),
    },
    orderChangeActions: {
      deliveryMethod: r.one.deliveryMethods({
        from: r.orderChangeActions.deliveryMethodId,
        to: r.deliveryMethods.id,
        where: notDeleted,
      }),
      discount: r.one.discounts({ from: r.orderChangeActions.discountId, to: r.discounts.id }),
      fee: r.one.fees({ from: r.orderChangeActions.feeId, to: r.fees.id }),
      fulfillment: r.one.fulfillments({
        from: r.orderChangeActions.fulfillmentId,
        to: r.fulfillments.id,
      }),
      lineItem: r.one.lineItems({ from: r.orderChangeActions.lineItemId, to: r.lineItems.id }),
      orderChange: r.one.orderChanges({
        from: r.orderChangeActions.orderChangeId,
        to: r.orderChanges.id,
      }),
      variant: r.one.variants({
        from: r.orderChangeActions.variantId,
        to: r.variants.id,
        where: notDeleted,
      }),
    },
    orderChanges: {
      canceledByAdminUser: whenType(
        r.one.adminUsers({ from: r.orderChanges.canceledById, to: r.adminUsers.id }),
        { canceledByType: 'admin_user' },
      ),
      canceledByApiKey: whenType(
        r.one.apiKeys({ from: r.orderChanges.canceledById, to: r.apiKeys.id }),
        { canceledByType: 'api_key' },
      ),
      claim: r.one.claims({ from: r.orderChanges.claimId, to: r.claims.id }),
      confirmedByAdminUser: whenType(
        r.one.adminUsers({ from: r.orderChanges.confirmedById, to: r.adminUsers.id }),
        { confirmedByType: 'admin_user' },
      ),
      confirmedByApiKey: whenType(
        r.one.apiKeys({ from: r.orderChanges.confirmedById, to: r.apiKeys.id }),
        { confirmedByType: 'api_key' },
      ),
      exchange: r.one.exchanges({ from: r.orderChanges.exchangeId, to: r.exchanges.id }),
      order: r.one.orders({ from: r.orderChanges.orderId, to: r.orders.id }),
      requestedByAdminUser: whenType(
        r.one.adminUsers({ from: r.orderChanges.requestedById, to: r.adminUsers.id }),
        { requestedByType: 'admin_user' },
      ),
      requestedByApiKey: whenType(
        r.one.apiKeys({ from: r.orderChanges.requestedById, to: r.apiKeys.id }),
        { requestedByType: 'api_key' },
      ),
      return: r.one.returns({ from: r.orderChanges.returnId, to: r.returns.id }),
      actions: r.many.orderChangeActions({
        from: r.orderChanges.id,
        to: r.orderChangeActions.orderChangeId,
      }),
    },
    orderDocuments: {
      order: r.one.orders({ from: r.orderDocuments.orderId, to: r.orders.id }),
      store: r.one.stores({ from: r.orderDocuments.storeId, to: r.stores.id, where: notDeleted }),
      uploadedByAdminUser: whenType(
        r.one.adminUsers({ from: r.orderDocuments.uploadedById, to: r.adminUsers.id }),
        { uploadedByType: 'admin_user' },
      ),
      uploadedByApiKey: whenType(
        r.one.apiKeys({ from: r.orderDocuments.uploadedById, to: r.apiKeys.id }),
        { uploadedByType: 'api_key' },
      ),
      uploadingCustomer: whenType(
        r.one.customers({ from: r.orderDocuments.uploadedById, to: r.customers.id }),
        { uploadedByType: 'customer' },
      ),
      files: r.many.files({
        from: r.orderDocuments.id,
        to: r.files.resourceId,
        where: { resourceType: 'order_document' },
      }),
    },
    orderGroups: {
      billAddress: r.one.addresses({ from: r.orderGroups.billAddressId, to: r.addresses.id }),
      cart: r.one.carts({ from: r.orderGroups.cartId, to: r.carts.id }),
      customer: r.one.customers({ from: r.orderGroups.customerId, to: r.customers.id }),
      shipAddress: r.one.addresses({ from: r.orderGroups.shipAddressId, to: r.addresses.id }),
      store: r.one.stores({ from: r.orderGroups.storeId, to: r.stores.id, where: notDeleted }),
      orders: r.many.orders({ from: r.orderGroups.id, to: r.orders.orderGroupId }),
      payments: r.many.payments({ from: r.orderGroups.id, to: r.payments.orderGroupId }),
    },
    orders: {
      approverAdminUser: whenType(
        r.one.adminUsers({ from: r.orders.approverId, to: r.adminUsers.id }),
        { approverType: 'admin_user' },
      ),
      approverApiKey: whenType(r.one.apiKeys({ from: r.orders.approverId, to: r.apiKeys.id }), {
        approverType: 'api_key',
      }),
      billAddress: r.one.addresses({ from: r.orders.billAddressId, to: r.addresses.id }),
      cancelReason: r.one.orderCancellationReasons({
        from: r.orders.cancelReasonId,
        to: r.orderCancellationReasons.id,
      }),
      cancelerAdminUser: whenType(
        r.one.adminUsers({ from: r.orders.cancelerId, to: r.adminUsers.id }),
        { cancelerType: 'admin_user' },
      ),
      cancelerApiKey: whenType(r.one.apiKeys({ from: r.orders.cancelerId, to: r.apiKeys.id }), {
        cancelerType: 'api_key',
      }),
      cart: r.one.carts({ from: r.orders.cartId, to: r.carts.id }),
      channel: r.one.channels({ from: r.orders.channelId, to: r.channels.id }),
      company: r.one.companies({ from: r.orders.companyId, to: r.companies.id }),
      createdByAdminUser: whenType(
        r.one.adminUsers({ from: r.orders.createdById, to: r.adminUsers.id }),
        { createdByType: 'admin_user' },
      ),
      createdByApiKey: whenType(r.one.apiKeys({ from: r.orders.createdById, to: r.apiKeys.id }), {
        createdByType: 'api_key',
      }),
      customer: r.one.customers({ from: r.orders.customerId, to: r.customers.id }),
      giftCard: r.one.giftCards({ from: r.orders.giftCardId, to: r.giftCards.id }),
      market: r.one.markets({ from: r.orders.marketId, to: r.markets.id }),
      orderGroup: r.one.orderGroups({ from: r.orders.orderGroupId, to: r.orderGroups.id }),
      preferredStockLocation: r.one.stockLocations({
        from: r.orders.preferredStockLocationId,
        to: r.stockLocations.id,
        where: notDeleted,
      }),
      seller: r.one.sellers({ from: r.orders.sellerId, to: r.sellers.id, where: notDeleted }),
      shipAddress: r.one.addresses({ from: r.orders.shipAddressId, to: r.addresses.id }),
      store: r.one.stores({ from: r.orders.storeId, to: r.stores.id, where: notDeleted }),
      activities: r.many.activities({
        from: r.orders.id,
        to: r.activities.subjectId,
        where: { subjectType: 'order' },
      }),
      claims: r.many.claims({ from: r.orders.id, to: r.claims.orderId }),
      commissionLines: r.many.commissionLines({ from: r.orders.id, to: r.commissionLines.orderId }),
      discounts: r.many.discounts({ from: r.orders.id, to: r.discounts.orderId }),
      exchanges: r.many.exchanges({ from: r.orders.id, to: r.exchanges.orderId }),
      fees: r.many.fees({ from: r.orders.id, to: r.fees.orderId }),
      fulfillmentItems: r.many.fulfillmentItems({
        from: r.orders.id,
        to: r.fulfillmentItems.orderId,
      }),
      fulfillments: r.many.fulfillments({ from: r.orders.id, to: r.fulfillments.orderId }),
      invoiceRequests: r.many.invoiceRequests({ from: r.orders.id, to: r.invoiceRequests.orderId }),
      invoices: r.many.invoices({ from: r.orders.id, to: r.invoices.orderId }),
      lineItems: r.many.lineItems({ from: r.orders.id, to: r.lineItems.orderId }),
      orderChanges: r.many.orderChanges({ from: r.orders.id, to: r.orderChanges.orderId }),
      orderDocuments: r.many.orderDocuments({ from: r.orders.id, to: r.orderDocuments.orderId }),
      orderPromotions: r.many.orderPromotions({ from: r.orders.id, to: r.orderPromotions.orderId }),
      paymentSessions: r.many.paymentSessions({
        from: r.orders.id,
        to: r.paymentSessions.orderId,
        where: notDeleted,
      }),
      paymentSplits: r.many.paymentSplits({ from: r.orders.id, to: r.paymentSplits.orderId }),
      payments: r.many.payments({ from: r.orders.id, to: r.payments.orderId }),
      refunds: r.many.refunds({ from: r.orders.id, to: r.refunds.orderId }),
      returns: r.many.returns({ from: r.orders.id, to: r.returns.orderId }),
      stockReservations: r.many.stockReservations({
        from: r.orders.id,
        to: r.stockReservations.orderId,
      }),
      storeCreditRefunds: r.many.storeCredits({
        from: r.orders.id,
        to: r.storeCredits.refundedOrderId,
        where: notDeleted,
      }),
      taxIdentifier: r.one.taxIdentifiers({
        from: r.orders.id,
        to: r.taxIdentifiers.ownerId,
        where: { ownerType: 'order' },
      }),
      /** Without the ones a return, an exchange or a claim added. */
      taxLines: r.many.taxLines({
        from: r.orders.id,
        to: r.taxLines.orderId,
        where: {
          returnLineItemId: { isNull: true },
          claimLineItemId: { isNull: true },
          exchangeLineItemId: { isNull: true },
        },
      }),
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
    returnLineItems: {
      fulfillmentItem: r.one.fulfillmentItems({
        from: r.returnLineItems.fulfillmentItemId,
        to: r.fulfillmentItems.id,
      }),
      lineItem: r.one.lineItems({ from: r.returnLineItems.lineItemId, to: r.lineItems.id }),
      return: r.one.returns({ from: r.returnLineItems.returnId, to: r.returns.id }),
      variant: r.one.variants({ from: r.returnLineItems.variantId, to: r.variants.id }),
      taxLines: r.many.taxLines({ from: r.returnLineItems.id, to: r.taxLines.returnLineItemId }),
    },
    returnReasons: {
      store: r.one.stores({ from: r.returnReasons.storeId, to: r.stores.id, where: notDeleted }),
      exchanges: r.many.exchanges({ from: r.returnReasons.id, to: r.exchanges.reasonId }),
      returns: r.many.returns({ from: r.returnReasons.id, to: r.returns.reasonId }),
    },
    returns: {
      createdByAdminUser: whenType(
        r.one.adminUsers({ from: r.returns.createdById, to: r.adminUsers.id }),
        { createdByType: 'admin_user' },
      ),
      createdByApiKey: whenType(r.one.apiKeys({ from: r.returns.createdById, to: r.apiKeys.id }), {
        createdByType: 'api_key',
      }),
      order: r.one.orders({ from: r.returns.orderId, to: r.orders.id }),
      reason: r.one.returnReasons({ from: r.returns.reasonId, to: r.returnReasons.id }),
      stockLocation: r.one.stockLocations({
        from: r.returns.stockLocationId,
        to: r.stockLocations.id,
        where: notDeleted,
      }),
      store: r.one.stores({ from: r.returns.storeId, to: r.stores.id, where: notDeleted }),
      deliveries: r.many.deliveries({
        from: r.returns.id,
        to: r.deliveries.ownerId,
        where: { ownerType: 'return' },
      }),
      orderChanges: r.many.orderChanges({ from: r.returns.id, to: r.orderChanges.returnId }),
      refunds: r.many.refunds({
        from: r.returns.id,
        to: r.refunds.originatorId,
        where: { originatorType: 'return' },
      }),
      returnLineItems: r.many.returnLineItems({
        from: r.returns.id,
        to: r.returnLineItems.returnId,
      }),
      shippingLabels: r.many.shippingLabels({
        from: r.returns.id,
        to: r.shippingLabels.ownerId,
        where: { ownerType: 'return' },
      }),
      storeCredits: r.many.storeCredits({
        from: r.returns.id,
        to: r.storeCredits.originatorId,
        where: { originatorType: 'return', ...notDeleted },
      }),
      customFields: r.many.customFields({
        from: r.returns.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'return' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.returns.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'return' },
      }),
    },
    taxLines: {
      cart: r.one.carts({ from: r.taxLines.cartId, to: r.carts.id }),
      claimLineItem: r.one.claimLineItems({
        from: r.taxLines.claimLineItemId,
        to: r.claimLineItems.id,
      }),
      exchangeLineItem: r.one.exchangeLineItems({
        from: r.taxLines.exchangeLineItemId,
        to: r.exchangeLineItems.id,
      }),
      fee: r.one.fees({ from: r.taxLines.feeId, to: r.fees.id }),
      fulfillment: r.one.fulfillments({ from: r.taxLines.fulfillmentId, to: r.fulfillments.id }),
      lineItem: r.one.lineItems({ from: r.taxLines.lineItemId, to: r.lineItems.id }),
      order: r.one.orders({ from: r.taxLines.orderId, to: r.orders.id }),
      originalTaxLine: r.one.taxLines({ from: r.taxLines.originalTaxLineId, to: r.taxLines.id }),
      returnLineItem: r.one.returnLineItems({
        from: r.taxLines.returnLineItemId,
        to: r.returnLineItems.id,
      }),
      taxRate: r.one.taxRates({ from: r.taxLines.taxRateId, to: r.taxRates.id, where: notDeleted }),
    },
  }))
