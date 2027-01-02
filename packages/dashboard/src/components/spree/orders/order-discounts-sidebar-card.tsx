import type { Order } from '@spree/admin-sdk'
import { type CurrencyCode, isPositiveMoney, isZeroMoney } from '@spree/core'
import {
  adminClient,
  holdsPermission,
  Money,
  Subject,
  usePermissions,
  useResourceKey,
} from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  cn,
  Dialog,
  DialogBody,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  Field,
  FieldGroup,
  FieldLabel,
  Input,
  Item,
  ItemActions,
  ItemContent,
  ItemTitle,
  Separator,
  useConfirm,
} from '@spree/dashboard-ui'
import { PlusIcon } from '@spree/dashboard-ui/icons'
import { useQuery } from '@tanstack/react-query'
import { type FormEvent, useEffect, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useOrderMutation } from '../../../hooks/use-order'

/** What the Discounts & Credit card reads; an order and a cart both carry it. */
export interface DiscountsCardRecord {
  id: string
  completed_at: string | null
  coupon_code: string | null
  discount_total: string | null
  gift_card_total: string | null
  currency: CurrencyCode
  gift_card?: Order['gift_card']
}

/**
 * The coupon code and gift card on a purchase. Editable on a draft order;
 * `readOnly` shows them only, as on the cart page, which carries no gift card
 * record and so shows what the gift card paid.
 */
export function DiscountsCard({
  order,
  readOnly = false,
}: {
  order: DiscountsCardRecord
  readOnly?: boolean
}) {
  const { t } = useTranslation()
  const orderId = order.id
  const confirm = useConfirm()
  const [giftCardOpen, setGiftCardOpen] = useState(false)
  const [couponOpen, setCouponOpen] = useState(false)

  const removeGiftCardMutation = useOrderMutation(orderId, () =>
    adminClient.orders.giftCards.remove(orderId, order.gift_card?.id ?? ''),
  )
  const removeCouponMutation = useOrderMutation(orderId, () =>
    adminClient.orders.discountCodes.delete(orderId, order.coupon_code ?? ''),
  )

  const isEditable = !readOnly && !order.completed_at
  // Applying or removing a gift card spends it, so the API asks for the gift
  // cards permission as well as the orders one.
  const { permissions, permissionKeys } = usePermissions()
  const canEditGiftCard =
    isEditable &&
    holdsPermission(permissionKeys, 'write_gift_cards', permissions.can('update', Subject.GiftCard))
  const couponPending = Boolean(order.coupon_code) && isZeroMoney(order.discount_total)

  return (
    <>
      <Card>
        <CardHeader>
          <CardTitle>{t('admin.orders.detail.gift_card_section.title')}</CardTitle>
        </CardHeader>
        <CardContent className="flex flex-col gap-3">
          {/* Discount code — editable on drafts; frozen after completion */}
          <div className="flex items-center justify-between gap-2">
            <div className="flex flex-col">
              <span className="text-base font-medium">
                {t('admin.orders.detail.discount_section.label')}
              </span>
              {order.coupon_code ? (
                <span className="font-mono text-xs text-muted-foreground">
                  {order.coupon_code}
                  {couponPending && ` · ${t('admin.orders.detail.discount_section.pending_hint')}`}
                </span>
              ) : (
                <span className="text-xs text-muted-foreground">
                  {t('admin.orders.detail.gift_card_section.none_applied')}
                </span>
              )}
            </div>
            {isEditable &&
              (order.coupon_code ? (
                <Button
                  size="sm"
                  variant="outline"
                  onClick={async () => {
                    if (
                      await confirm({
                        message: t('admin.orders.detail.discount_section.remove_confirm_message', {
                          code: order.coupon_code,
                        }),
                        variant: 'destructive',
                        confirmLabel: t('admin.actions.remove'),
                      })
                    ) {
                      removeCouponMutation.mutate(undefined)
                    }
                  }}
                  disabled={removeCouponMutation.isPending}
                >
                  {t('admin.actions.remove')}
                </Button>
              ) : (
                <Button size="sm" variant="outline" onClick={() => setCouponOpen(true)}>
                  <PlusIcon className="size-4" />
                  {t('admin.actions.apply')}
                </Button>
              ))}
          </div>

          <Separator />

          {/* Gift card */}
          <div className="flex items-center justify-between gap-2">
            <div className="flex flex-col">
              <span className="text-base font-medium">
                {t('admin.orders.detail.gift_card_section.gift_card_label')}
              </span>
              {order.gift_card ? (
                <span className="text-xs text-muted-foreground">
                  {order.gift_card.code} ·{' '}
                  <Money amount={order.gift_card_total} currency={order.currency} />
                </span>
              ) : isPositiveMoney(order.gift_card_total) ? (
                <span className="text-xs text-muted-foreground">
                  <Money amount={order.gift_card_total} currency={order.currency} />
                </span>
              ) : (
                <span className="text-xs text-muted-foreground">
                  {t('admin.orders.detail.gift_card_section.none_applied')}
                </span>
              )}
            </div>
            {/* A placed order neither takes nor gives back a gift card */}
            {canEditGiftCard &&
              (order.gift_card ? (
                <Button
                  size="sm"
                  variant="outline"
                  onClick={async () => {
                    if (
                      await confirm({
                        message: t('admin.orders.detail.confirm.remove_gift_card_message', {
                          code: order.gift_card?.code,
                        }),
                        variant: 'destructive',
                        confirmLabel: t('admin.actions.remove'),
                      })
                    ) {
                      removeGiftCardMutation.mutate(undefined)
                    }
                  }}
                  disabled={removeGiftCardMutation.isPending}
                >
                  {t('admin.actions.remove')}
                </Button>
              ) : (
                <Button size="sm" variant="outline" onClick={() => setGiftCardOpen(true)}>
                  <PlusIcon className="size-4" />
                  {t('admin.actions.apply')}
                </Button>
              ))}
          </div>
        </CardContent>
      </Card>

      {isEditable && (
        <>
          <ApplyGiftCardDialog
            orderId={orderId}
            open={giftCardOpen}
            onOpenChange={setGiftCardOpen}
          />
          <CouponCodeDialog orderId={orderId} open={couponOpen} onOpenChange={setCouponOpen} />
        </>
      )}
    </>
  )
}

function CouponCodeDialog({
  orderId,
  open,
  onOpenChange,
}: {
  orderId: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const [code, setCode] = useState('')

  const promotionsQuery = useQuery({
    queryKey: useResourceKey('promotions', 'coupon-options'),
    queryFn: () => adminClient.promotions.list({ kind_eq: 'coupon_code', limit: 100 }),
    enabled: open,
  })
  const couponPromotions = (promotionsQuery.data?.data ?? []).filter((promotion) => promotion.code)

  const mutation = useOrderMutation(orderId, (params: { code: string }) =>
    adminClient.orders.discountCodes.create(orderId, params),
  )

  function handleSubmit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    const trimmed = code.trim()
    if (!trimmed) return
    mutation.mutate(
      { code: trimmed },
      {
        onSuccess: () => {
          setCode('')
          onOpenChange(false)
        },
      },
    )
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.orders.detail.discount_section.apply_dialog_title')}</DialogTitle>
          <DialogDescription>
            {t('admin.orders.detail.discount_section.apply_dialog_description')}
          </DialogDescription>
        </DialogHeader>
        <form onSubmit={handleSubmit}>
          <DialogBody>
            <FieldGroup>
              <Field>
                <FieldLabel htmlFor="coupon-code">{t('admin.fields.code.label')}</FieldLabel>
                <Input
                  id="coupon-code"
                  name="code"
                  value={code}
                  onChange={(e) => setCode(e.target.value)}
                  placeholder={t('admin.orders.detail.discount_section.code_placeholder')}
                  required
                  autoFocus
                />
              </Field>
              {couponPromotions.length > 0 && (
                <Field>
                  <FieldLabel>
                    {t('admin.orders.detail.discount_section.promotions_label')}
                  </FieldLabel>
                  <div className="flex max-h-48 flex-col gap-1 overflow-y-auto">
                    {couponPromotions.map((promotion) => (
                      <Item
                        key={promotion.id}
                        variant="outline"
                        size="sm"
                        render={<button type="button" />}
                        onClick={() => setCode(promotion.code ?? '')}
                        className={cn(
                          'flex-nowrap py-2 text-left hover:bg-accent',
                          code === promotion.code && 'border-primary',
                        )}
                      >
                        <ItemContent className="min-w-0">
                          <ItemTitle className="block truncate font-normal">
                            {promotion.name}
                          </ItemTitle>
                        </ItemContent>
                        <ItemActions className="font-mono text-xs text-muted-foreground">
                          {promotion.code}
                        </ItemActions>
                      </Item>
                    ))}
                  </div>
                </Field>
              )}
              {mutation.isError && (
                <p className="text-base text-destructive" role="alert">
                  {(mutation.error as Error).message}
                </p>
              )}
            </FieldGroup>
          </DialogBody>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={mutation.isPending}>
              {t('admin.actions.apply')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}

function ApplyGiftCardDialog({
  orderId,
  open,
  onOpenChange,
}: {
  orderId: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const [code, setCode] = useState('')
  const mutation = useOrderMutation(orderId, (params: { code: string }) =>
    adminClient.orders.giftCards.apply(orderId, params),
  )

  // Drop a settled attempt's error when the dialog closes, so reopening it
  // doesn't greet the user with a stale "not found".
  function handleOpenChange(next: boolean) {
    if (!next && !mutation.isPending) mutation.reset()
    onOpenChange(next)
  }

  function clearSettledError() {
    if (mutation.isError) mutation.reset()
  }

  // Closing never resets an in-flight request, so one that fails after the
  // dialog is gone keeps its error into the next open. Clear it while closed.
  useEffect(() => {
    if (!open && mutation.isError) mutation.reset()
  }, [open, mutation.isError, mutation.reset])

  function handleSubmit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    const trimmed = code.trim()
    if (!trimmed) return
    mutation.mutate(
      { code: trimmed },
      {
        onSuccess: () => {
          setCode('')
          handleOpenChange(false)
        },
      },
    )
  }

  return (
    <Dialog open={open} onOpenChange={handleOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.orders.detail.gift_card_section.apply_dialog_title')}</DialogTitle>
          <DialogDescription>
            {t('admin.orders.detail.gift_card_section.apply_dialog_description')}
          </DialogDescription>
        </DialogHeader>
        <form onSubmit={handleSubmit}>
          <DialogBody>
            <FieldGroup>
              <Field>
                <FieldLabel htmlFor="gift-card-code">{t('admin.fields.code.label')}</FieldLabel>
                <Input
                  id="gift-card-code"
                  name="code"
                  value={code}
                  onChange={(e) => {
                    setCode(e.target.value)
                    clearSettledError()
                  }}
                  placeholder={t('admin.orders.detail.gift_card_section.code_placeholder')}
                  required
                  autoFocus
                />
              </Field>
              {mutation.isError && (
                <p className="text-base text-destructive" role="alert">
                  {(mutation.error as Error).message}
                </p>
              )}
            </FieldGroup>
          </DialogBody>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => handleOpenChange(false)}>
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={mutation.isPending}>
              {mutation.isPending ? t('admin.actions.saving') : t('admin.actions.add')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}
