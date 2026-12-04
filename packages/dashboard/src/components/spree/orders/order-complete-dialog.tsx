import { type Order, type OrderGroup, SpreeError } from '@spree/admin-sdk'
import { adminClient, usePermissions, useResourceMutation } from '@spree/dashboard-core'
import {
  Alert,
  AlertDescription,
  AlertTitle,
  Button,
  Dialog,
  DialogBody,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  toastManager,
} from '@spree/dashboard-ui'
import { CircleAlertIcon } from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { orderQueryKey } from '../../../hooks/use-order'

const OVERRIDE_PERMISSION = 'write_order_overrides'

/**
 * The messages of the checkout requirements a draft does not meet, as the
 * complete endpoint lists them in its 422, or undefined for any other error.
 */
function unmetRequirements(error: unknown): string[] | undefined {
  if (!(error instanceof SpreeError) || error.code !== 'order_cannot_complete') return undefined

  const details = error.details as unknown as
    | { code?: string; errors?: Array<{ message?: string }> }
    | undefined
  if (details?.code !== 'requirements_not_met') return undefined

  return (details.errors ?? []).flatMap((requirement) => requirement.message ?? [])
}

/**
 * Confirms completing a draft. When the draft lacks what checkout requires —
 * items, an email, a shipping address, a delivery method — the dialog lists
 * them, and staff holding the order overrides permission can complete it
 * anyway, as for a phone or B2B order whose details follow.
 */
export function OrderCompleteDialog({
  orderId,
  onClose,
  onCompleted,
}: {
  orderId: string
  onClose: () => void
  onCompleted: (result: Order | OrderGroup) => void
}) {
  const { t } = useTranslation()
  const { permissionKeys } = usePermissions()
  const canOverride = permissionKeys.includes(OVERRIDE_PERMISSION)
  const [requirements, setRequirements] = useState<string[]>([])

  const completeMutation = useResourceMutation({
    mutationFn: (skipRequirements: boolean) =>
      adminClient.orders.complete(orderId, skipRequirements ? { skip_requirements: true } : {}),
    invalidate: [orderQueryKey(orderId)],
    // Announced by the caller, because what to say depends on whether the
    // order divided.
    successMessage: false,
    // Unmet requirements are listed in the dialog rather than toasted.
    errorMessage: false,
    onSuccess: (result) => {
      onClose()
      onCompleted(result)
    },
    onError: (error) => {
      const unmet = unmetRequirements(error)
      if (unmet?.length) {
        setRequirements(unmet)
        return
      }

      toastManager.add({
        type: 'error',
        title:
          (error instanceof SpreeError && error.message) ||
          t('admin.orders.detail.errors.complete_failed'),
      })
    },
  })

  const blocked = requirements.length > 0

  return (
    <Dialog open onOpenChange={(open) => !open && onClose()}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.orders.detail.complete.title')}</DialogTitle>
          {!blocked && (
            <DialogDescription>
              {t('admin.orders.detail.confirm.complete_message')}
            </DialogDescription>
          )}
        </DialogHeader>

        {blocked && (
          <DialogBody className="flex flex-col gap-3">
            <Alert variant="destructive">
              <CircleAlertIcon />
              <AlertTitle>{t('admin.orders.detail.complete.requirements_title')}</AlertTitle>
              <AlertDescription>
                <ul className="list-disc pl-4">
                  {requirements.map((message) => (
                    <li key={message}>{message}</li>
                  ))}
                </ul>
              </AlertDescription>
            </Alert>
            <p className="text-muted-foreground text-sm">
              {canOverride
                ? t('admin.orders.detail.complete.override_help')
                : t('admin.orders.detail.complete.no_override_help')}
            </p>
          </DialogBody>
        )}

        <DialogFooter>
          <Button type="button" variant="outline" onClick={onClose}>
            {t('admin.actions.cancel')}
          </Button>
          {!blocked && (
            <Button
              type="button"
              onClick={() => completeMutation.mutate(false)}
              disabled={completeMutation.isPending}
            >
              {t('admin.orders.detail.dropdown.complete_order')}
            </Button>
          )}
          {blocked && canOverride && (
            <Button
              type="button"
              onClick={() => completeMutation.mutate(true)}
              disabled={completeMutation.isPending}
            >
              {t('admin.orders.detail.complete.complete_anyway')}
            </Button>
          )}
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}
