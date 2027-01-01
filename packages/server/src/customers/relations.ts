import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import * as schema from '../db/schema'
import { whenType } from '../db/when-type'

export const customersRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    addresses: {
      ownerCompany: whenType(r.one.companies({ from: r.addresses.ownerId, to: r.companies.id }), {
        ownerType: 'company',
      }),
      ownerCustomer: whenType(r.one.customers({ from: r.addresses.ownerId, to: r.customers.id }), {
        ownerType: 'customer',
      }),
      fulfillments: r.many.fulfillments({ from: r.addresses.id, to: r.fulfillments.addressId }),
      customFields: r.many.customFields({
        from: r.addresses.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'address' },
      }),
    },
    companies: {
      defaultBillAddress: r.one.addresses({
        from: r.companies.defaultBillAddressId,
        to: r.addresses.id,
      }),
      defaultShipAddress: r.one.addresses({
        from: r.companies.defaultShipAddressId,
        to: r.addresses.id,
      }),
      parent: r.one.companies({ from: r.companies.parentId, to: r.companies.id }),
      registeredBy: r.one.customers({ from: r.companies.registeredById, to: r.customers.id }),
      /** The membership of the customer who registered the company, while they are still a member. */
      registrantMembership: r.one.companyMemberships({
        from: [r.companies.id, r.companies.registeredById],
        to: [r.companyMemberships.companyId, r.companyMemberships.customerId],
      }),
      store: r.one.stores({ from: r.companies.storeId, to: r.stores.id, where: notDeleted }),
      addresses: r.many.addresses({
        from: r.companies.id,
        to: r.addresses.ownerId,
        where: { ownerType: 'company' },
      }),
      catalogAssignments: r.many.catalogAssignments({
        from: r.companies.id,
        to: r.catalogAssignments.assignableId,
        where: { assignableType: 'company' },
      }),
      children: r.many.companies({ from: r.companies.id, to: r.companies.parentId }),
      invitations: r.many.companyInvitations({
        from: r.companies.id,
        to: r.companyInvitations.companyId,
      }),
      memberships: r.many.companyMemberships({
        from: r.companies.id,
        to: r.companyMemberships.companyId,
      }),
      roles: r.many.companyRoles({ from: r.companies.id, to: r.companyRoles.companyId }),
      taxExemptionCertificates: r.many.taxExemptionCertificates({
        from: r.companies.id,
        to: r.taxExemptionCertificates.companyId,
      }),
      taxIdentifiers: r.many.taxIdentifiers({
        from: r.companies.id,
        to: r.taxIdentifiers.ownerId,
        where: { ownerType: 'company' },
      }),
      customFields: r.many.customFields({
        from: r.companies.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'company' },
      }),
      externalReferences: r.many.externalReferences({
        from: r.companies.id,
        to: r.externalReferences.resourceId,
        where: { resourceType: 'company' },
      }),
    },
    companyInvitations: {
      company: r.one.companies({ from: r.companyInvitations.companyId, to: r.companies.id }),
      customer: r.one.customers({ from: r.companyInvitations.customerId, to: r.customers.id }),
      inviter: r.one.customers({ from: r.companyInvitations.inviterId, to: r.customers.id }),
      role: r.one.companyRoles({ from: r.companyInvitations.roleId, to: r.companyRoles.id }),
    },
    companyMemberships: {
      company: r.one.companies({ from: r.companyMemberships.companyId, to: r.companies.id }),
      customer: r.one.customers({ from: r.companyMemberships.customerId, to: r.customers.id }),
      role: r.one.companyRoles({ from: r.companyMemberships.roleId, to: r.companyRoles.id }),
    },
    companyRoles: {
      company: r.one.companies({ from: r.companyRoles.companyId, to: r.companies.id }),
      invitations: r.many.companyInvitations({
        from: r.companyRoles.id,
        to: r.companyInvitations.roleId,
      }),
      memberships: r.many.companyMemberships({
        from: r.companyRoles.id,
        to: r.companyMemberships.roleId,
      }),
    },
    consentRecords: {
      ownerCustomer: whenType(
        r.one.customers({ from: r.consentRecords.ownerId, to: r.customers.id }),
        { ownerType: 'customer' },
      ),
      ownerOrder: whenType(r.one.orders({ from: r.consentRecords.ownerId, to: r.orders.id }), {
        ownerType: 'order',
      }),
      store: r.one.stores({ from: r.consentRecords.storeId, to: r.stores.id, where: notDeleted }),
    },
    customerGroupUsers: {
      customer: whenType(
        r.one.customers({ from: r.customerGroupUsers.customerId, to: r.customers.id }),
        { customerType: 'customer' },
      ),
      customerGroup: r.one.customerGroups({
        from: r.customerGroupUsers.customerGroupId,
        to: r.customerGroups.id,
        where: notDeleted,
      }),
    },
    customerGroups: {
      store: r.one.stores({ from: r.customerGroups.storeId, to: r.stores.id, where: notDeleted }),
      catalogAssignments: r.many.catalogAssignments({
        from: r.customerGroups.id,
        to: r.catalogAssignments.assignableId,
        where: { assignableType: 'customer_group' },
      }),
      customerGroupUsers: r.many.customerGroupUsers({
        from: r.customerGroups.id,
        to: r.customerGroupUsers.customerGroupId,
      }),
    },
    customers: {
      billAddress: r.one.addresses({ from: r.customers.billAddressId, to: r.addresses.id }),
      shipAddress: r.one.addresses({ from: r.customers.shipAddressId, to: r.addresses.id }),
      store: r.one.stores({ from: r.customers.storeId, to: r.stores.id, where: notDeleted }),
      activities: r.many.activities({
        from: r.customers.id,
        to: r.activities.subjectId,
        where: { subjectType: 'customer' },
      }),
      /** The address book. */
      addresses: r.many.addresses({
        from: r.customers.id,
        to: r.addresses.ownerId,
        where: { ownerType: 'customer', ...notDeleted },
      }),
      /** Open and abandoned carts, not the ones that became orders. */
      carts: r.many.carts({
        from: r.customers.id,
        to: r.carts.customerId,
        where: schema.cartFilters.incomplete,
      }),
      companyMemberships: r.many.companyMemberships({
        from: r.customers.id,
        to: r.companyMemberships.customerId,
      }),
      completedOrders: r.many.orders({
        from: r.customers.id,
        to: r.orders.customerId,
        where: schema.orderFilters.complete,
      }),
      consentRecords: r.many.consentRecords({
        from: r.customers.id,
        to: r.consentRecords.ownerId,
        where: { ownerType: 'customer' },
      }),
      creditCards: r.many.creditCards({
        from: r.customers.id,
        to: r.creditCards.customerId,
        where: notDeleted,
      }),
      customerGroupUsers: r.many.customerGroupUsers({
        from: r.customers.id,
        to: r.customerGroupUsers.customerId,
        where: { customerType: 'customer' },
      }),
      dataRequests: r.many.dataRequests({ from: r.customers.id, to: r.dataRequests.customerId }),
      gatewayCustomers: r.many.gatewayCustomers({
        from: r.customers.id,
        to: r.gatewayCustomers.customerId,
      }),
      giftCards: r.many.giftCards({ from: r.customers.id, to: r.giftCards.customerId }),
      invitations: r.many.invitations({
        from: r.customers.id,
        to: r.invitations.inviteeId,
        where: { inviteeType: 'customer', ...notDeleted },
      }),
      orders: r.many.orders({ from: r.customers.id, to: r.orders.customerId }),
      paymentSetupSessions: r.many.paymentSetupSessions({
        from: r.customers.id,
        to: r.paymentSetupSessions.customerId,
        where: notDeleted,
      }),
      promotionRuleUsers: r.many.promotionRuleUsers({
        from: r.customers.id,
        to: r.promotionRuleUsers.customerId,
      }),
      promotionRules: r.many.promotionRules({
        from: r.customers.id.through(r.promotionRuleUsers.customerId),
        to: r.promotionRules.id.through(r.promotionRuleUsers.promotionRuleId),
      }),
      registeredCompanies: r.many.companies({
        from: r.customers.id,
        to: r.companies.registeredById,
      }),
      roleUsers: r.many.roleUsers({
        from: r.customers.id,
        to: r.roleUsers.userId,
        where: { userType: 'customer' },
      }),
      sentInvitations: r.many.invitations({
        from: r.customers.id,
        to: r.invitations.inviterId,
        where: { inviterType: 'customer', ...notDeleted },
      }),
      storeCredits: r.many.storeCredits({
        from: r.customers.id,
        to: r.storeCredits.customerId,
        where: notDeleted,
      }),
      submittedTaxExemptionCertificates: r.many.taxExemptionCertificates({
        from: r.customers.id,
        to: r.taxExemptionCertificates.submittedById,
      }),
      taxIdentifiers: r.many.taxIdentifiers({
        from: r.customers.id,
        to: r.taxIdentifiers.ownerId,
        where: { ownerType: 'customer' },
      }),
      wishlists: r.many.wishlists({ from: r.customers.id, to: r.wishlists.customerId }),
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
    dataRequests: {
      customer: r.one.customers({ from: r.dataRequests.customerId, to: r.customers.id }),
      requestedBy: r.one.adminUsers({ from: r.dataRequests.requestedById, to: r.adminUsers.id }),
      store: r.one.stores({ from: r.dataRequests.storeId, to: r.stores.id, where: notDeleted }),
      files: r.many.files({
        from: r.dataRequests.id,
        to: r.files.resourceId,
        where: { resourceType: 'data_request' },
      }),
    },
    newsletterSubscribers: {
      customer: r.one.customers({ from: r.newsletterSubscribers.customerId, to: r.customers.id }),
      store: r.one.stores({
        from: r.newsletterSubscribers.storeId,
        to: r.stores.id,
        where: notDeleted,
      }),
      customFields: r.many.customFields({
        from: r.newsletterSubscribers.id,
        to: r.customFields.resourceId,
        where: { resourceType: 'newsletter_subscriber' },
      }),
    },
    taxExemptionCertificates: {
      company: r.one.companies({ from: r.taxExemptionCertificates.companyId, to: r.companies.id }),
      submittedBy: r.one.customers({
        from: r.taxExemptionCertificates.submittedById,
        to: r.customers.id,
      }),
      taxExemptionReason: r.one.taxExemptionReasons({
        from: r.taxExemptionCertificates.taxExemptionReasonId,
        to: r.taxExemptionReasons.id,
      }),
      verifiedBy: r.one.adminUsers({
        from: r.taxExemptionCertificates.verifiedById,
        to: r.adminUsers.id,
      }),
      files: r.many.files({
        from: r.taxExemptionCertificates.id,
        to: r.files.resourceId,
        where: { resourceType: 'tax_exemption_certificate' },
      }),
    },
    taxExemptionReasons: {
      store: r.one.stores({
        from: r.taxExemptionReasons.storeId,
        to: r.stores.id,
        where: notDeleted,
      }),
      taxExemptionCertificates: r.many.taxExemptionCertificates({
        from: r.taxExemptionReasons.id,
        to: r.taxExemptionCertificates.taxExemptionReasonId,
      }),
    },
    taxIdentifiers: {
      ownerBusinessEntity: whenType(
        r.one.businessEntities({ from: r.taxIdentifiers.ownerId, to: r.businessEntities.id }),
        { ownerType: 'business_entity' },
      ),
      ownerCart: whenType(r.one.carts({ from: r.taxIdentifiers.ownerId, to: r.carts.id }), {
        ownerType: 'cart',
      }),
      ownerCompany: whenType(
        r.one.companies({ from: r.taxIdentifiers.ownerId, to: r.companies.id }),
        { ownerType: 'company' },
      ),
      ownerCustomer: whenType(
        r.one.customers({ from: r.taxIdentifiers.ownerId, to: r.customers.id }),
        { ownerType: 'customer' },
      ),
      ownerOrder: whenType(r.one.orders({ from: r.taxIdentifiers.ownerId, to: r.orders.id }), {
        ownerType: 'order',
      }),
      ownerSeller: whenType(r.one.sellers({ from: r.taxIdentifiers.ownerId, to: r.sellers.id }), {
        ownerType: 'seller',
      }),
    },
  }))
