import type { DigitalLink, Order } from '@spree/admin-sdk'
import { formatStoreDateTime, RecordItem, RecordItems, useStore } from '@spree/dashboard-core'
import {
  Button,
  Card,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
  StatusBadge,
  useConfirm,
} from '@spree/dashboard-ui'
import { DownloadIcon, MailIcon, RotateCcwIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import { useResendDigitalLinks, useResetDigitalLink } from '../../hooks/use-digital-assets'

interface LinkRow {
  link: DigitalLink
  itemName: string
}

export function OrderDigitalLinksCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const { timezone } = useStore()
  const confirm = useConfirm()
  const resetLink = useResetDigitalLink(order.id)
  const resendEmail = useResendDigitalLinks(order.id)

  const rows: LinkRow[] = (order.items ?? []).flatMap((item) =>
    (item.digital_links ?? []).map((link) => ({ link, itemName: item.name })),
  )

  if (rows.length === 0) return null

  async function handleReset(row: LinkRow) {
    const confirmed = await confirm({
      title: t('admin.digital_links.reset_title'),
      message: t('admin.digital_links.reset_description', { name: row.link.filename }),
    })
    if (confirmed) await resetLink.mutateAsync(row.link.id)
  }

  // `authorizable` already folds both refusal reasons; the specific one is
  // what the merchant needs to see, so it is named rather than inferred.
  function statusFor(link: DigitalLink): 'expired' | 'used_up' | 'available' {
    if (link.expired) return 'expired'
    if (link.access_limit_exceeded) return 'used_up'
    return 'available'
  }

  return (
    <Section>
      <SectionHeader>
        <SectionTitle>
          <DownloadIcon className="size-4" />
          {t('admin.digital_links.title')}
        </SectionTitle>
        <SectionActions>
          <Button
            type="button"
            variant="outline"
            size="sm"
            disabled={resendEmail.isPending}
            onClick={async () => {
              if (
                await confirm({
                  title: t('admin.digital_links.resend_title', { email: order.email }),
                  message: t('admin.digital_links.resend_message'),
                  confirmLabel: t('admin.actions.send'),
                })
              ) {
                resendEmail.mutate(undefined)
              }
            }}
          >
            <MailIcon className="size-4" />
            {t('admin.digital_links.resend_email')}
          </Button>
        </SectionActions>
      </SectionHeader>
      <Card>
        <RecordItems>
          {rows.map((row) => (
            <RecordItem
              key={row.link.id}
              title={row.link.filename}
              status={
                <StatusBadge
                  status={statusFor(row.link)}
                  label={t(`admin.digital_links.status.${statusFor(row.link)}`)}
                />
              }
              details={[
                row.itemName,
                `${t('admin.digital_links.columns.downloads')}: ${row.link.access_counter}`,
                row.link.expires_at
                  ? `${t('admin.digital_links.columns.expires')}: ${formatStoreDateTime(row.link.expires_at, timezone)}`
                  : t('admin.digital_links.never_expires'),
              ]}
              actions={
                <Button
                  type="button"
                  variant="ghost"
                  size="sm"
                  disabled={resetLink.isPending}
                  onClick={() => handleReset(row)}
                >
                  <RotateCcwIcon className="size-4" />
                  {t('admin.digital_links.reset')}
                </Button>
              }
            />
          ))}
        </RecordItems>
      </Card>
    </Section>
  )
}
