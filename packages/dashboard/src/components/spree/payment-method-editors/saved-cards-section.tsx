import type { PaymentMethod, SavedCardSync } from '@spree/admin-sdk'
import { Can, ImportButton, type PanelImport, Subject, usePermissions } from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardAction,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'
import { useLatestSavedCardSync, useLinkSavedCards } from '../../../hooks/use-payment-methods'

/** How many unmatched provider customers the report lists before "and N more". */
const UNMATCHED_SHOWN = 10

/**
 * Links customers to the cards already saved at the method's provider
 * account: a sync for providers that list their cards, and a CSV import for
 * providers that only confirm them. Card numbers never pass through Spree.
 */
export function SavedCardsSection({
  paymentMethod,
  onImportCreated,
}: {
  paymentMethod: PaymentMethod
  onImportCreated: (imp: PanelImport) => void
}) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  // The runs list customer emails, and linking writes customer cards.
  const canLink =
    paymentMethod.supports_saved_card_linking &&
    permissions.can('update', Subject.PaymentMethod) &&
    permissions.can('update', Subject.Customer)
  const canImport = paymentMethod.supports_saved_card_verification
  const { data: latest } = useLatestSavedCardSync(paymentMethod.id, { enabled: canLink })
  const linkSavedCards = useLinkSavedCards(paymentMethod.id)
  const running = latest?.status === 'pending' || latest?.status === 'running'

  if (!canLink && !canImport) return null

  return (
    <Can I="update" a={Subject.PaymentMethod}>
      <Card>
        <CardHeader>
          <CardTitle>{t('admin.payment_methods.saved_cards.title')}</CardTitle>
          <CardDescription>{t('admin.payment_methods.saved_cards.description')}</CardDescription>
          <CardAction className="flex gap-2">
            {canImport && (
              <ImportButton
                type="saved_cards"
                subject={Subject.Customer}
                params={{ payment_method_id: paymentMethod.id }}
                label={t('admin.payment_methods.saved_cards.import')}
                onCreated={onImportCreated}
              />
            )}
            {canLink && (
              <Button
                type="button"
                size="sm"
                disabled={running || linkSavedCards.isPending}
                onClick={() => linkSavedCards.mutate()}
              >
                {running
                  ? t('admin.payment_methods.saved_cards.linking')
                  : t('admin.payment_methods.saved_cards.link')}
              </Button>
            )}
          </CardAction>
        </CardHeader>
        {latest && (
          <CardContent>
            <SavedCardSyncReport sync={latest} />
          </CardContent>
        )}
      </Card>
    </Can>
  )
}

function SavedCardSyncReport({ sync }: { sync: SavedCardSync }) {
  const { t } = useTranslation()
  const unmatched = sync.unmatched_customers.slice(0, UNMATCHED_SHOWN)
  const more = sync.unmatched_customers_count - unmatched.length

  return (
    <div className="flex flex-col gap-2 text-sm" data-testid="saved-card-sync-report">
      <div className="flex items-center gap-2">
        <span className="font-medium">{t('admin.payment_methods.saved_cards.last_run')}</span>
        <Badge variant={sync.status === 'failed' ? 'destructive' : 'secondary'}>
          {t(`admin.payment_methods.saved_cards.statuses.${sync.status}`, {
            defaultValue: sync.status,
          })}
        </Badge>
      </div>
      {sync.status === 'failed' && sync.error_message && (
        <p className="text-destructive">{sync.error_message}</p>
      )}
      <p className="text-muted-foreground">
        {t('admin.payment_methods.saved_cards.summary', {
          matched: sync.matched_customers_count,
          linked: sync.linked_cards_count,
          skipped: sync.skipped_cards_count,
        })}
      </p>
      {sync.unmatched_customers_count > 0 && (
        <div className="flex flex-col gap-1">
          <p className="text-muted-foreground">
            {t('admin.payment_methods.saved_cards.unmatched', {
              count: sync.unmatched_customers_count,
            })}
          </p>
          <ul className="list-inside list-disc text-muted-foreground">
            {unmatched.map((customer) => (
              <li key={customer.profile_id}>
                {customer.email ?? t('admin.payment_methods.saved_cards.no_email')}{' '}
                <span className="font-mono text-xs">{customer.profile_id}</span>
                {customer.reason && (
                  <>
                    {' — '}
                    {t(`admin.payment_methods.saved_cards.reasons.${customer.reason}`)}
                  </>
                )}
              </li>
            ))}
          </ul>
          {more > 0 && (
            <p className="text-muted-foreground">
              {t('admin.payment_methods.saved_cards.unmatched_more', { count: more })}
            </p>
          )}
        </div>
      )}
    </div>
  )
}
