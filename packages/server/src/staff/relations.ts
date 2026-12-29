import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const staffRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    adminUsers: {
      approvedOrders: r.many.orders({
        from: r.adminUsers.id,
        to: r.orders.approverId,
        where: { approverType: 'admin_user' },
      }),
      canceledOrders: r.many.orders({
        from: r.adminUsers.id,
        to: r.orders.cancelerId,
        where: { cancelerType: 'admin_user' },
      }),
      createdClaims: r.many.claims({
        from: r.adminUsers.id,
        to: r.claims.createdById,
        where: { createdByType: 'admin_user' },
      }),
      createdExchanges: r.many.exchanges({
        from: r.adminUsers.id,
        to: r.exchanges.createdById,
        where: { createdByType: 'admin_user' },
      }),
      createdGiftCardBatches: r.many.giftCardBatches({
        from: r.adminUsers.id,
        to: r.giftCardBatches.createdById,
      }),
      createdGiftCards: r.many.giftCards({ from: r.adminUsers.id, to: r.giftCards.createdById }),
      createdOrders: r.many.orders({
        from: r.adminUsers.id,
        to: r.orders.createdById,
        where: { createdByType: 'admin_user' },
      }),
      createdReturns: r.many.returns({
        from: r.adminUsers.id,
        to: r.returns.createdById,
        where: { createdByType: 'admin_user' },
      }),
      createdStoreCredits: r.many.storeCredits({
        from: r.adminUsers.id,
        to: r.storeCredits.createdById,
        // One without a type is from before Spree recorded it, when only staff could create them.
        where: {
          OR: [{ createdByType: 'admin_user' }, { createdByType: { isNull: true } }],
          ...notDeleted,
        },
      }),
      exports: r.many.exports({ from: r.adminUsers.id, to: r.exports.userId }),
      invitations: r.many.invitations({
        from: r.adminUsers.id,
        to: r.invitations.inviteeId,
        where: { inviteeType: 'admin_user', ...notDeleted },
      }),
      refundedRefunds: r.many.refunds({
        from: r.adminUsers.id,
        to: r.refunds.refunderId,
        where: { refunderType: 'admin_user' },
      }),
      roleUsers: r.many.roleUsers({
        from: r.adminUsers.id,
        to: r.roleUsers.userId,
        where: { userType: 'admin_user' },
      }),
      savedReports: r.many.savedReports({ from: r.adminUsers.id, to: r.savedReports.userId }),
      sentInvitations: r.many.invitations({
        from: r.adminUsers.id,
        to: r.invitations.inviterId,
        where: { inviterType: 'admin_user', ...notDeleted },
      }),
      files: r.many.files({
        from: r.adminUsers.id,
        to: r.files.resourceId,
        where: { resourceType: 'admin_user' },
      }),
    },
    allowedOrigins: {
      store: r.one.stores({ from: r.allowedOrigins.storeId, to: r.stores.id, where: notDeleted }),
    },
    apiKeys: {
      channel: r.one.channels({ from: r.apiKeys.channelId, to: r.channels.id }),
      createdByAdminUser: whenType(
        r.one.adminUsers({ from: r.apiKeys.createdById, to: r.adminUsers.id }),
        { createdByType: 'admin_user' },
      ),
      createdByApiKey: whenType(r.one.apiKeys({ from: r.apiKeys.createdById, to: r.apiKeys.id }), {
        createdByType: 'api_key',
      }),
      revokedByAdminUser: whenType(
        r.one.adminUsers({ from: r.apiKeys.revokedById, to: r.adminUsers.id }),
        { revokedByType: 'admin_user' },
      ),
      revokedByApiKey: whenType(r.one.apiKeys({ from: r.apiKeys.revokedById, to: r.apiKeys.id }), {
        revokedByType: 'api_key',
      }),
      store: r.one.stores({ from: r.apiKeys.storeId, to: r.stores.id, where: notDeleted }),
    },
    invitations: {
      inviteeAdminUser: whenType(
        r.one.adminUsers({ from: r.invitations.inviteeId, to: r.adminUsers.id }),
        { inviteeType: 'admin_user' },
      ),
      inviteeCustomer: whenType(
        r.one.customers({ from: r.invitations.inviteeId, to: r.customers.id }),
        { inviteeType: 'customer' },
      ),
      inviterAdminUser: whenType(
        r.one.adminUsers({ from: r.invitations.inviterId, to: r.adminUsers.id }),
        { inviterType: 'admin_user' },
      ),
      inviterCustomer: whenType(
        r.one.customers({ from: r.invitations.inviterId, to: r.customers.id }),
        { inviterType: 'customer' },
      ),
      resourceSeller: whenType(
        r.one.sellers({ from: r.invitations.resourceId, to: r.sellers.id }),
        {
          resourceType: 'seller',
        },
      ),
      resourceStore: whenType(r.one.stores({ from: r.invitations.resourceId, to: r.stores.id }), {
        resourceType: 'store',
      }),
      role: r.one.roles({ from: r.invitations.roleId, to: r.roles.id }),
      roleUser: r.one.roleUsers({ from: r.invitations.id, to: r.roleUsers.invitationId }),
    },
    roleUsers: {
      invitation: r.one.invitations({
        from: r.roleUsers.invitationId,
        to: r.invitations.id,
        where: notDeleted,
      }),
      role: r.one.roles({ from: r.roleUsers.roleId, to: r.roles.id }),
      userAdminUser: whenType(r.one.adminUsers({ from: r.roleUsers.userId, to: r.adminUsers.id }), {
        userType: 'admin_user',
      }),
      userCustomer: whenType(r.one.customers({ from: r.roleUsers.userId, to: r.customers.id }), {
        userType: 'customer',
      }),
    },
    roles: {
      resourceSeller: whenType(r.one.sellers({ from: r.roles.resourceId, to: r.sellers.id }), {
        resourceType: 'seller',
      }),
      resourceStore: whenType(r.one.stores({ from: r.roles.resourceId, to: r.stores.id }), {
        resourceType: 'store',
      }),
      invitations: r.many.invitations({
        from: r.roles.id,
        to: r.invitations.roleId,
        where: notDeleted,
      }),
      roleUsers: r.many.roleUsers({ from: r.roles.id, to: r.roleUsers.roleId }),
    },
  }))
