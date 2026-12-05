import type { DigitalLink, Order } from '@spree/admin-sdk'
import { formatStoreDateTime, usePermissions, useStore } from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardAction,
  CardContent,
  CardHeader,
  CardTitle,
  RowActions,
  StatusBadge,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  useConfirm,
} from '@spree/dashboard-ui'
import { BanIcon, MailIcon, RotateCcwIcon, UndoIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import {
  type DigitalLinkAction,
  useDigitalLinkAction,
  useResendDigitalLinks,
} from '../../hooks/use-digital-assets'

interface LinkRow {
  link: DigitalLink
  itemName: string
}

export function OrderDigitalLinksCard({ order }: { order: Order }) {
  const { t } = useTranslation()
  const { timezone } = useStore()
  const confirm = useConfirm()
  const { permissionKeys } = usePermissions()
  const canManage = permissionKeys.includes('write_orders')
  const mutations = {
    reset: useDigitalLinkAction(order.id, 'reset'),
    revoke: useDigitalLinkAction(order.id, 'revoke'),
    restore: useDigitalLinkAction(order.id, 'restore'),
  }
  const resendEmail = useResendDigitalLinks(order.id)

  const rows: LinkRow[] = (order.items ?? []).flatMap((item) =>
    (item.digital_links ?? []).map((link) => ({ link, itemName: item.name })),
  )

  if (rows.length === 0) return null

  // The email lists only links that were not revoked, and is not sent at all
  // when none is left.
  const allRevoked = rows.every((row) => row.link.revoked)

  // Reset and restore give access back; revoke takes it away.
  async function confirmAndRun(action: DigitalLinkAction, row: LinkRow) {
    const confirmed = await confirm({
      title: t(`admin.digital_links.${action}_title`),
      message: t(`admin.digital_links.${action}_description`, { name: row.link.filename }),
      ...(action === 'reset' ? {} : { confirmLabel: t(`admin.digital_links.${action}`) }),
      ...(action === 'revoke' ? { variant: 'destructive' as const } : {}),
    })
    if (confirmed) await mutations[action].mutateAsync(row.link.id)
  }

  // `authorizable` already folds every refusal reason; the specific one is
  // what the merchant needs to see, so it is named rather than inferred.
  // Revoked comes first: restoring is the only way back from it.
  function statusFor(link: DigitalLink): 'revoked' | 'expired' | 'used_up' | 'available' {
    if (link.revoked) return 'revoked'
    if (link.expired) return 'expired'
    if (link.access_limit_exceeded) return 'used_up'
    return 'available'
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.digital_links.title')}</CardTitle>
        <CardAction>
          <Button
            type="button"
            variant="outline"
            size="sm"
            disabled={resendEmail.isPending || allRevoked}
            onClick={() => resendEmail.mutate(undefined)}
          >
            <MailIcon className="mr-2 size-4" />
            {t('admin.digital_links.resend_email')}
          </Button>
        </CardAction>
      </CardHeader>
      <CardContent>
        <div className="overflow-x-auto">
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>{t('admin.digital_links.columns.file')}</TableHead>
                <TableHead>{t('admin.digital_links.columns.item')}</TableHead>
                <TableHead>{t('admin.digital_links.columns.downloads')}</TableHead>
                <TableHead>{t('admin.digital_links.columns.expires')}</TableHead>
                <TableHead>{t('admin.digital_links.columns.status')}</TableHead>
                <TableHead />
              </TableRow>
            </TableHeader>
            <TableBody>
              {rows.map((row) => (
                <TableRow key={row.link.id}>
                  <TableCell className="font-medium">{row.link.filename}</TableCell>
                  <TableCell className="text-muted-foreground">{row.itemName}</TableCell>
                  <TableCell className="tabular-nums">{row.link.access_counter}</TableCell>
                  <TableCell className="text-muted-foreground">
                    {row.link.expires_at
                      ? formatStoreDateTime(row.link.expires_at, timezone)
                      : t('admin.digital_links.never_expires')}
                  </TableCell>
                  <TableCell>
                    <StatusBadge
                      status={statusFor(row.link)}
                      label={t(`admin.digital_links.status.${statusFor(row.link)}`)}
                    />
                  </TableCell>
                  <TableCell className="text-right">
                    <RowActions
                      actions={[
                        {
                          key: 'reset',
                          label: t('admin.digital_links.reset'),
                          icon: <RotateCcwIcon className="size-4" />,
                          // Reset never undoes a revoke, so it is offered once
                          // access is back.
                          visible: canManage && !row.link.revoked,
                          disabled: mutations.reset.isPending,
                          onSelect: () => confirmAndRun('reset', row),
                        },
                        {
                          key: 'revoke',
                          label: t('admin.digital_links.revoke'),
                          icon: <BanIcon className="size-4" />,
                          destructive: true,
                          visible: canManage && !row.link.revoked,
                          disabled: mutations.revoke.isPending,
                          onSelect: () => confirmAndRun('revoke', row),
                        },
                        {
                          key: 'restore',
                          label: t('admin.digital_links.restore'),
                          icon: <UndoIcon className="size-4" />,
                          visible: canManage && row.link.revoked,
                          disabled: mutations.restore.isPending,
                          onSelect: () => confirmAndRun('restore', row),
                        },
                      ]}
                    />
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </div>
      </CardContent>
    </Card>
  )
}
