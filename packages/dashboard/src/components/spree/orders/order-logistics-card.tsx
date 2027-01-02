import type { Order } from '@spree/admin-sdk'
import { DetailList, ReadRow } from '@spree/dashboard-core'
import { Card, CardContent, CardHeader, CardTitle } from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'

/**
 * What is being shipped, and what is still owed for it.
 *
 * Both halves are read from what the order froze at placement rather than
 * re-derived from the catalog: a carton resized months later must not silently
 * restate the volume a forwarder already quoted against.
 */
export function OrderLogisticsCard({ order }: { order: Pick<Order, 'freight_summary'> }) {
  const { t } = useTranslation()

  const freight = order.freight_summary

  // Nothing measured is an ordinary retail order, which this card has
  // nothing to say about.
  if (!freight) return null

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.orders.detail.logistics.title')}</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-2">
        <DetailList>
          {freight.total_units != null && (
            <ReadRow label={t('admin.orders.detail.logistics.units')}>
              {String(freight.total_units)}
            </ReadRow>
          )}
          {freight.total_cartons != null && (
            <ReadRow label={t('admin.orders.detail.logistics.cartons')}>
              {String(freight.total_cartons)}
            </ReadRow>
          )}
          {freight.total_pallets != null && (
            <ReadRow label={t('admin.orders.detail.logistics.pallets')}>
              {String(freight.total_pallets)}
            </ReadRow>
          )}
          {freight.total_volume != null && (
            <ReadRow label={t('admin.orders.detail.logistics.volume')}>
              {t('admin.orders.detail.logistics.cbm', { value: freight.total_volume })}
            </ReadRow>
          )}
          {freight.total_weight != null && (
            <ReadRow label={t('admin.orders.detail.logistics.weight')}>
              {t('admin.orders.detail.logistics.kg', { value: freight.total_weight })}
            </ReadRow>
          )}
        </DetailList>
        {/* Said plainly rather than left to be inferred from the figures:
                an incomplete rollup understates every one of them. */}
        {freight.complete === false && (
          <p className="text-base text-muted-foreground">
            {t('admin.orders.detail.logistics.incomplete')}
          </p>
        )}
      </CardContent>
    </Card>
  )
}
