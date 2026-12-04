import { adminClient, i18n, useResourceMutation } from '@spree/dashboard-core'

export function useResendDigitalLinks(orderId: string) {
  return useResourceMutation({
    mutationFn: () => adminClient.orders.resendDigitalLinks(orderId),
    successMessage: i18n.t('admin.messages.digital_links_email_sent'),
  })
}

export type DigitalLinkAction = 'reset' | 'revoke' | 'restore'

const DIGITAL_LINK_ACTION_MESSAGES: Record<DigitalLinkAction, string> = {
  reset: 'admin.messages.digital_link_reset',
  revoke: 'admin.messages.digital_link_revoked',
  restore: 'admin.messages.digital_link_restored',
}

export function useDigitalLinkAction(orderId: string, action: DigitalLinkAction) {
  return useResourceMutation({
    mutationFn: (id: string) => adminClient.digitalLinks[action](id),
    invalidate: [['orders', orderId]],
    successMessage: i18n.t(DIGITAL_LINK_ACTION_MESSAGES[action]),
  })
}
