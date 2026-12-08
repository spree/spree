import type { Payment } from '@spree/admin-sdk'
import { type CurrencyCode, compareMoney, isPositiveMoney } from '@spree/core'
import {
  currencyParts,
  formatAmount,
  mapSpreeErrorsToForm,
  normalizeMoneyInput,
  useMoneyLocale,
} from '@spree/dashboard-core'
import {
  Button,
  Dialog,
  DialogBody,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
} from '@spree/dashboard-ui'
import { useState } from 'react'
import { Controller, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { useRefundPayment } from '../../../hooks/use-order'
import { ReasonField } from '../reason-field'

type RefundFormValues = { amount: string; refund_reason_id: string }

/**
 * Gives money back on a payment without a return: the amount starts at what
 * is left to refund, and the gateway is asked when the form is sent.
 */
export function PaymentRefundDialog({
  orderId,
  orderGroupId,
  payment,
  refundable,
  currency,
  open,
  onOpenChange,
}: {
  orderId: string
  orderGroupId?: string | null
  payment: Payment
  /** What is left to refund, as the order sees it. */
  refundable: string
  currency: CurrencyCode
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const moneyLocale = useMoneyLocale()
  const { decimal, symbol } = currencyParts(currency, moneyLocale)
  const maximum = formatAmount(refundable, currency, moneyLocale)

  const form = useForm<RefundFormValues>({
    defaultValues: { amount: refundable.replace('.', decimal), refund_reason_id: '' },
  })
  const { errors, isSubmitting } = form.formState
  const mutation = useRefundPayment(orderId, orderGroupId)
  // The dialog stays open until the gateway answers: closing it mid-request
  // and reopening it would offer the same refund again. Read from the request,
  // not the form, because reseeding the form clears its submitting flag.
  const sending = mutation.isPending
  function changeOpen(next: boolean) {
    if (!next && sending) return
    onOpenChange(next)
  }

  // Start from what is left to refund each time the dialog opens, and only
  // then: an order refreshing while it is open must not overwrite the amount.
  const [seededOpen, setSeededOpen] = useState(false)
  if (open !== seededOpen) {
    setSeededOpen(open)
    if (open) form.reset({ amount: refundable.replace('.', decimal), refund_reason_id: '' })
  }

  const typedAmount = normalizeMoneyInput(form.watch('amount'), moneyLocale)

  async function onSubmit(values: RefundFormValues) {
    const amount = normalizeMoneyInput(values.amount, moneyLocale)
    if (!isPositiveMoney(amount)) {
      form.setError('amount', { message: t('admin.orders.detail.refund_form.amount_positive') })
      return
    }
    if (compareMoney(amount, refundable) > 0) {
      form.setError('amount', {
        message: t('admin.orders.detail.refund_form.amount_too_large', { amount: maximum }),
      })
      return
    }

    try {
      await mutation.mutateAsync({
        payment_id: payment.id,
        amount,
        ...(values.refund_reason_id ? { refund_reason_id: values.refund_reason_id } : {}),
      })
      onOpenChange(false)
    } catch (error) {
      mapSpreeErrorsToForm(error, form.setError)
    }
  }

  return (
    <Dialog open={open} onOpenChange={changeOpen}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>
            {t('admin.orders.detail.refund_form.title', { number: payment.number })}
          </DialogTitle>
          <DialogDescription>{t('admin.orders.detail.refund_form.description')}</DialogDescription>
        </DialogHeader>
        <form onSubmit={form.handleSubmit(onSubmit)}>
          <DialogBody>
            {errors.root?.message && (
              <p className="text-base text-destructive" role="alert">
                {errors.root.message}
              </p>
            )}
            <FieldGroup>
              <Field>
                <FieldLabel htmlFor="refund-amount">{t('admin.fields.amount.label')}</FieldLabel>
                <InputGroup>
                  <InputGroupAddon>
                    <InputGroupText>{symbol}</InputGroupText>
                  </InputGroupAddon>
                  <InputGroupInput
                    id="refund-amount"
                    type="text"
                    inputMode="decimal"
                    aria-invalid={!!errors.amount || undefined}
                    {...form.register('amount')}
                  />
                </InputGroup>
                <FieldDescription>
                  {t('admin.orders.detail.refund_form.amount_help', { amount: maximum })}
                </FieldDescription>
                <FieldError errors={[errors.amount]} />
              </Field>
              <Controller
                control={form.control}
                name="refund_reason_id"
                render={({ field }) => (
                  <ReasonField
                    kind="refund-reasons"
                    value={field.value}
                    onChange={field.onChange}
                    creatable
                  />
                )}
              />
            </FieldGroup>
          </DialogBody>
          <DialogFooter>
            <Button
              type="button"
              variant="outline"
              disabled={sending}
              onClick={() => changeOpen(false)}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={isSubmitting || sending}>
              {isSubmitting || sending
                ? t('admin.orders.detail.refund_form.submitting')
                : isPositiveMoney(typedAmount)
                  ? t('admin.orders.detail.refund_form.submit_amount', {
                      amount: formatAmount(typedAmount, currency, moneyLocale),
                    })
                  : t('admin.orders.detail.refund_form.submit')}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  )
}
