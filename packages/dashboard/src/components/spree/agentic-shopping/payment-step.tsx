import { type AgenticShoppingPaymentMethod, SpreeError } from '@spree/admin-sdk'
import { Subject, usePermissions, useStore } from '@spree/dashboard-core'
import {
  Button,
  Item,
  ItemContent,
  ItemDescription,
  ItemTitle,
  Label,
  Switch,
} from '@spree/dashboard-ui'
import { Loader2Icon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import { useId } from 'react'
import { useTranslation } from 'react-i18next'
import { useTestAgentPayment } from '../../../hooks/use-agentic-shopping'
import { useUpdatePaymentMethod } from '../../../hooks/use-payment-methods'
import { GuideStatus, RequirementList } from './requirements'

const KEY = 'admin.pages.settings.agentic_shopping.steps.payment'

/** Whether agents can pay with each payment method the checkout offers, and how to turn it on. */
export function PaymentStep({ methods }: { methods: AgenticShoppingPaymentMethod[] }) {
  const { t } = useTranslation()
  const { storeId } = useStore()

  return (
    <>
      {methods.length === 0 ? (
        <p className="text-base">{t(`${KEY}.empty`)}</p>
      ) : (
        <ul className="w-full divide-y divide-border-subtle rounded-lg border border-border-subtle">
          {methods.map((method) => (
            <PaymentMethodItem key={method.id} method={method} />
          ))}
        </ul>
      )}
      <Link to="/$storeId/settings/payment-methods" params={{ storeId }} className="link text-base">
        {t(`${KEY}.manage`)}
      </Link>
    </>
  )
}

function PaymentMethodItem({ method }: { method: AgenticShoppingPaymentMethod }) {
  const { t } = useTranslation()
  const supported = method.agent_payments_supported

  return (
    <Item
      render={<li />}
      className="rounded-none border-0 px-3.5 py-3"
      data-payment-method={method.name}
    >
      <ItemContent>
        <ItemTitle>
          {method.name}
          {supported && <GuideStatus status={method.status} />}
        </ItemTitle>
        {supported ? (
          <AgentPaymentSetup method={method} />
        ) : (
          <ItemDescription>{t(`${KEY}.checkout_only`)}</ItemDescription>
        )}
      </ItemContent>
    </Item>
  )
}

function AgentPaymentSetup({ method }: { method: AgenticShoppingPaymentMethod }) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const canUpdate = permissions.can('update', Subject.PaymentMethod)
  const update = useUpdatePaymentMethod(method.id, { showValidationErrors: true })
  const test = useTestAgentPayment(method.id)
  const switchId = useId()

  const enabled = method.agent_payments_enabled
  // The API refuses it too. A method already on can always be turned off.
  const blocked = !enabled && method.requirements.some(({ status }) => status === 'unmet')

  return (
    <div className="flex flex-col items-start gap-3 pt-2">
      <RequirementList requirements={method.requirements} />

      <div className="flex flex-col gap-1">
        <div className="flex items-center gap-2">
          <Switch
            id={switchId}
            aria-label={t(`${KEY}.switch_label`, { name: method.name })}
            checked={update.isPending ? !enabled : enabled}
            disabled={!canUpdate || blocked || update.isPending}
            onCheckedChange={(checked) => update.mutate({ agent_payments_enabled: checked })}
          />
          <Label htmlFor={switchId}>{t(`${KEY}.switch`)}</Label>
        </div>
        {blocked && <p className="text-muted-foreground text-sm">{t(`${KEY}.switch_help`)}</p>}
      </div>

      {canUpdate && (
        <div className="flex flex-col items-start gap-1">
          <Button
            type="button"
            variant="outline"
            size="sm"
            disabled={test.isPending}
            onClick={() => test.mutate()}
          >
            {test.isPending && <Loader2Icon className="size-4 animate-spin" />}
            {t(`${KEY}.test`)}
          </Button>
          <p className="text-muted-foreground text-sm">{t(`${KEY}.test_help`)}</p>
          <TestOutcome test={test} />
        </div>
      )}
    </div>
  )
}

function TestOutcome({ test }: { test: ReturnType<typeof useTestAgentPayment> }) {
  const { t } = useTranslation()
  if (!test.data && !test.error) return null

  let text: string
  if (test.data?.succeeded) {
    text = t(`${KEY}.test_succeeded`)
  } else if (
    test.error instanceof SpreeError &&
    test.error.code === 'agent_payment_test_unsupported'
  ) {
    text = t(`${KEY}.test_unsupported`)
  } else {
    text = t(`${KEY}.test_failed`, {
      message: test.data?.error_message ?? test.error?.message ?? '',
    })
  }

  return (
    <p
      role="status"
      className={test.data?.succeeded ? 'text-base text-success' : 'text-base text-destructive'}
    >
      {text}
    </p>
  )
}
