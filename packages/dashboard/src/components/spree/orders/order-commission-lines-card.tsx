import type { CommissionLine, Order } from '@spree/admin-sdk'
import { Money, RecordItem, RecordItems } from '@spree/dashboard-core'
import { Card, CardContent, Section, SectionHeader, SectionTitle } from '@spree/dashboard-ui'
import { PercentIcon } from '@spree/dashboard-ui/icons'
import type { TFunction } from 'i18next'
import { useTranslation } from 'react-i18next'
import { useOrderCommissionLines } from '../../../hooks/use-order'
import { commissionRateLabel } from '../../../lib/commission-line-rate-label'

function commissionSubjectLabel(line: CommissionLine, order: Order, t: TFunction) {
  if (line.line_item_id) {
    const item = order.items?.find((row) => row.id === line.line_item_id)
    return item?.name ?? t('admin.orders.detail.commission_lines.line_item_fallback')
  }

  if (line.fulfillment_id) {
    return t('admin.orders.detail.commission_lines.delivery')
  }

  return t('admin.orders.detail.commission_lines.subject_fallback')
}

export function CommissionLinesCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const { data, isSuccess, isError, isPending } = useOrderCommissionLines(order.id, {
    enabled: !!order.completed_at,
  })

  if (!order.completed_at) return null

  const lines = data?.data ?? []
  if (isPending) return null
  if (isError) {
    return (
      <Section>
        <SectionHeader>
          <SectionTitle tint="green">
            <PercentIcon className="size-4" />
            {t('admin.orders.detail.commission_lines.title')}
          </SectionTitle>
        </SectionHeader>
        <Card>
          <CardContent>
            <p className="text-base text-muted-foreground">{t('admin.errors.failed_to_load')}</p>
          </CardContent>
        </Card>
      </Section>
    )
  }
  if (!isSuccess || lines.length === 0) return null

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="green">
          <PercentIcon className="size-4" />
          {t('admin.orders.detail.commission_lines.title')}
        </SectionTitle>
      </SectionHeader>
      <Card>
        <RecordItems>
          {lines.map((line) => (
            <RecordItem
              key={line.id}
              title={commissionSubjectLabel(line, order, t)}
              details={[
                commissionRateLabel(line, order, t),
                <span key="fee">
                  {t('admin.orders.detail.commission_lines.column_fee')}{' '}
                  <Money amount={line.amount} currency={line.currency} />
                </span>,
                <span key="tax">
                  {t('admin.orders.detail.commission_lines.column_tax')}{' '}
                  <Money amount={line.tax_amount} currency={line.currency} />
                </span>,
              ]}
              amount={<Money amount={line.total} currency={line.currency} />}
            />
          ))}
        </RecordItems>
      </Card>
    </Section>
  )
}
