import type { IntegrationTypeDefinition } from '@spree/admin-sdk'
import { Button } from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'
import {
  IntegrationPromoItem,
  useConnectableIntegrations,
  useConnectIntegration,
} from '../integrations/integration-promo'

// Email marketing services that can send customer emails in Spree's place.
const EMAIL_INTEGRATION_TYPES = ['klaviyo']

const isEmailType = (type: IntegrationTypeDefinition) => EMAIL_INTEGRATION_TYPES.includes(type.type)

/**
 * Promotes an installed email marketing service, such as Klaviyo, on the
 * email settings page while the store has not switched it on.
 */
export function EmailIntegrationPromo() {
  const { t } = useTranslation()
  const connectable = useConnectableIntegrations(isEmailType)
  const { connect, sheet } = useConnectIntegration()

  if (connectable.length === 0) return null

  return (
    <>
      {connectable.map(({ type, integration }) => (
        <IntegrationPromoItem
          key={type.type}
          name={type.name}
          logoUrl={type.logo_url}
          title={t('admin.pages.settings.emails.integration_promo.title', { name: type.name })}
          description={t('admin.pages.settings.emails.integration_promo.description', {
            name: type.name,
          })}
          action={
            <Button type="button" size="sm" onClick={() => connect({ type, integration })}>
              {t('admin.integrations.connect_cta')}
            </Button>
          }
        />
      ))}
      {sheet}
    </>
  )
}
