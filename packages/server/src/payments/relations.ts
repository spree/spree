import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const paymentsRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    creditCards: {
      customer: r.one.customers({ from: r.creditCards.customerId, to: r.customers.id }),
      gatewayCustomer: r.one.gatewayCustomers({
        from: r.creditCards.gatewayCustomerId,
        to: r.gatewayCustomers.id,
      }),
      paymentMethod: r.one.paymentMethods({
        from: r.creditCards.paymentMethodId,
        to: r.paymentMethods.id,
        where: notDeleted,
      }),
      payments: r.many.payments({
        from: r.creditCards.id,
        to: r.payments.sourceId,
        where: { sourceType: 'credit_card' },
      }),
      customFields: r.many.customFields({
        from: r.creditCards.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'credit_card' },
      }),
    },
    gatewayCustomers: {
      customer: r.one.customers({ from: r.gatewayCustomers.customerId, to: r.customers.id }),
      paymentMethod: r.one.paymentMethods({
        from: r.gatewayCustomers.paymentMethodId,
        to: r.paymentMethods.id,
        where: notDeleted,
      }),
    },
    paymentCaptureEvents: {
      payment: r.one.payments({ from: r.paymentCaptureEvents.paymentId, to: r.payments.id }),
    },
    paymentMethodRules: {
      paymentMethod: r.one.paymentMethods({
        from: r.paymentMethodRules.paymentMethodId,
        to: r.paymentMethods.id,
        where: notDeleted,
      }),
    },
    paymentMethods: {
      store: r.one.stores({ from: r.paymentMethods.storeId, to: r.stores.id, where: notDeleted }),
      creditCards: r.many.creditCards({
        from: r.paymentMethods.id,
        to: r.creditCards.paymentMethodId,
        where: notDeleted,
      }),
      gatewayCustomers: r.many.gatewayCustomers({
        from: r.paymentMethods.id,
        to: r.gatewayCustomers.paymentMethodId,
      }),
      paymentMethodRules: r.many.paymentMethodRules({
        from: r.paymentMethods.id,
        to: r.paymentMethodRules.paymentMethodId,
      }),
      paymentSessions: r.many.paymentSessions({
        from: r.paymentMethods.id,
        to: r.paymentSessions.paymentMethodId,
        where: notDeleted,
      }),
      paymentSetupSessions: r.many.paymentSetupSessions({
        from: r.paymentMethods.id,
        to: r.paymentSetupSessions.paymentMethodId,
        where: notDeleted,
      }),
      payments: r.many.payments({ from: r.paymentMethods.id, to: r.payments.paymentMethodId }),
      customFields: r.many.customFields({
        from: r.paymentMethods.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'payment_method' },
      }),
    },
    paymentSessions: {
      cart: r.one.carts({ from: r.paymentSessions.cartId, to: r.carts.id }),
      customer: r.one.customers({ from: r.paymentSessions.customerId, to: r.customers.id }),
      order: r.one.orders({ from: r.paymentSessions.orderId, to: r.orders.id }),
      paymentMethod: r.one.paymentMethods({
        from: r.paymentSessions.paymentMethodId,
        to: r.paymentMethods.id,
        where: notDeleted,
      }),
      payment: r.one.payments({ from: r.paymentSessions.externalId, to: r.payments.responseCode }),
    },
    paymentSetupSessions: {
      customer: r.one.customers({ from: r.paymentSetupSessions.customerId, to: r.customers.id }),
      paymentMethod: r.one.paymentMethods({
        from: r.paymentSetupSessions.paymentMethodId,
        to: r.paymentMethods.id,
        where: notDeleted,
      }),
      paymentSourceCreditCard: whenType(
        r.one.creditCards({ from: r.paymentSetupSessions.paymentSourceId, to: r.creditCards.id }),
        { paymentSourceType: 'credit_card' },
      ),
      paymentSourcePaymentSource: whenType(
        r.one.paymentSources({
          from: r.paymentSetupSessions.paymentSourceId,
          to: r.paymentSources.id,
        }),
        { paymentSourceType: 'payment_source' },
      ),
    },
    paymentSources: {
      customer: r.one.customers({ from: r.paymentSources.customerId, to: r.customers.id }),
      paymentMethod: r.one.paymentMethods({
        from: r.paymentSources.paymentMethodId,
        to: r.paymentMethods.id,
        where: notDeleted,
      }),
      customFields: r.many.customFields({
        from: r.paymentSources.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'payment_source' },
      }),
    },
    paymentSplits: {
      order: r.one.orders({ from: r.paymentSplits.orderId, to: r.orders.id }),
      payment: r.one.payments({ from: r.paymentSplits.paymentId, to: r.payments.id }),
    },
    payments: {
      cart: r.one.carts({ from: r.payments.cartId, to: r.carts.id }),
      order: r.one.orders({ from: r.payments.orderId, to: r.orders.id }),
      orderGroup: r.one.orderGroups({ from: r.payments.orderGroupId, to: r.orderGroups.id }),
      paymentMethod: r.one.paymentMethods({
        from: r.payments.paymentMethodId,
        to: r.paymentMethods.id,
      }),
      sourceCreditCard: whenType(
        r.one.creditCards({ from: r.payments.sourceId, to: r.creditCards.id }),
        { sourceType: 'credit_card' },
      ),
      sourcePaymentSource: whenType(
        r.one.paymentSources({ from: r.payments.sourceId, to: r.paymentSources.id }),
        { sourceType: 'payment_source' },
      ),
      sourceStoreCredit: whenType(
        r.one.storeCredits({ from: r.payments.sourceId, to: r.storeCredits.id }),
        { sourceType: 'store_credit' },
      ),
      captureEvents: r.many.paymentCaptureEvents({
        from: r.payments.id,
        to: r.paymentCaptureEvents.paymentId,
      }),
      paymentSession: r.one.paymentSessions({
        from: r.payments.responseCode,
        to: r.paymentSessions.externalId,
        where: notDeleted,
      }),
      paymentSplits: r.many.paymentSplits({ from: r.payments.id, to: r.paymentSplits.paymentId }),
      refunds: r.many.refunds({ from: r.payments.id, to: r.refunds.paymentId }),
      customFields: r.many.customFields({
        from: r.payments.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'payment' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.payments.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'payment' },
      }),
    },
    refundReasons: {
      store: r.one.stores({ from: r.refundReasons.storeId, to: r.stores.id, where: notDeleted }),
      refunds: r.many.refunds({ from: r.refundReasons.id, to: r.refunds.refundReasonId }),
    },
    refunds: {
      order: r.one.orders({ from: r.refunds.orderId, to: r.orders.id }),
      originatorClaim: whenType(r.one.claims({ from: r.refunds.originatorId, to: r.claims.id }), {
        originatorType: 'claim',
      }),
      originatorExchange: whenType(
        r.one.exchanges({ from: r.refunds.originatorId, to: r.exchanges.id }),
        { originatorType: 'exchange' },
      ),
      originatorReturn: whenType(
        r.one.returns({ from: r.refunds.originatorId, to: r.returns.id }),
        {
          originatorType: 'return',
        },
      ),
      payment: r.one.payments({ from: r.refunds.paymentId, to: r.payments.id }),
      reason: r.one.refundReasons({ from: r.refunds.refundReasonId, to: r.refundReasons.id }),
      refunderAdminUser: whenType(
        r.one.adminUsers({ from: r.refunds.refunderId, to: r.adminUsers.id }),
        { refunderType: 'admin_user' },
      ),
      refunderApiKey: whenType(r.one.apiKeys({ from: r.refunds.refunderId, to: r.apiKeys.id }), {
        refunderType: 'api_key',
      }),
      customFields: r.many.customFields({
        from: r.refunds.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'refund' },
      }),
    },
    storeCreditEvents: {
      originatorGiftCard: whenType(
        r.one.giftCards({ from: r.storeCreditEvents.originatorId, to: r.giftCards.id }),
        { originatorType: 'gift_card' },
      ),
      originatorRefund: whenType(
        r.one.refunds({ from: r.storeCreditEvents.originatorId, to: r.refunds.id }),
        { originatorType: 'refund' },
      ),
      storeCredit: r.one.storeCredits({
        from: r.storeCreditEvents.storeCreditId,
        to: r.storeCredits.id,
        where: notDeleted,
      }),
      payment: r.one.payments({
        from: r.storeCreditEvents.authorizationCode,
        to: r.payments.responseCode,
        where: { sourceType: 'store_credit' },
      }),
    },
    storeCredits: {
      createdByAdminUser: whenType(
        r.one.adminUsers({ from: r.storeCredits.createdById, to: r.adminUsers.id }),
        { createdByType: 'admin_user' },
      ),
      createdByApiKey: whenType(
        r.one.apiKeys({ from: r.storeCredits.createdById, to: r.apiKeys.id }),
        { createdByType: 'api_key' },
      ),
      customer: r.one.customers({ from: r.storeCredits.customerId, to: r.customers.id }),
      originatorClaim: whenType(
        r.one.claims({ from: r.storeCredits.originatorId, to: r.claims.id }),
        { originatorType: 'claim' },
      ),
      originatorExchange: whenType(
        r.one.exchanges({ from: r.storeCredits.originatorId, to: r.exchanges.id }),
        { originatorType: 'exchange' },
      ),
      originatorGiftCard: whenType(
        r.one.giftCards({ from: r.storeCredits.originatorId, to: r.giftCards.id }),
        { originatorType: 'gift_card' },
      ),
      originatorReturn: whenType(
        r.one.returns({ from: r.storeCredits.originatorId, to: r.returns.id }),
        { originatorType: 'return' },
      ),
      refundedOrder: r.one.orders({ from: r.storeCredits.refundedOrderId, to: r.orders.id }),
      store: r.one.stores({ from: r.storeCredits.storeId, to: r.stores.id, where: notDeleted }),
      payments: r.many.payments({
        from: r.storeCredits.id,
        to: r.payments.sourceId,
        where: { sourceType: 'store_credit' },
      }),
      storeCreditEvents: r.many.storeCreditEvents({
        from: r.storeCredits.id,
        to: r.storeCreditEvents.storeCreditId,
        where: notDeleted,
      }),
      customFields: r.many.customFields({
        from: r.storeCredits.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'store_credit' },
      }),
    },
  }))
