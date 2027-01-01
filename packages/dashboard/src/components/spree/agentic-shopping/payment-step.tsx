import { type AgenticShoppingPaymentMethod, SpreeError } from '@spree/admin-sdk'
import { Subject, usePermissions, useStore } from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardFooter,
  ProviderRow,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  Switch,
} from '@spree/dashboard-ui'
import { Loader2Icon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useTestAgentPayment } from '../../../hooks/use-agentic-shopping'
import { usePaymentMethods, useUpdatePaymentMethod } from '../../../hooks/use-payment-methods'
import { RequirementList, requirementText } from './requirements'

const KEY = 'admin.pages.settings.agentic_shopping.steps.payment'

/**
 * A row for each payment method agents can pay with, whose setup opens in a
 * sheet. The rest need nothing, so they are only named.
 */
export function PaymentStep({ methods }: { methods: AgenticShoppingPaymentMethod[] }) {
  const { t, i18n } = useTranslation()
  const { storeId } = useStore()
  const { data: records } = usePaymentMethods({ enabled: methods.length > 0 })
  const [settingUp, setSettingUp] = useState<string | null>(null)
  const supported = methods.filter((method) => method.agent_payments_supported)
  const checkoutOnly = methods.filter((method) => !method.agent_payments_supported)
  const opened = supported.find((method) => method.id === settingUp)
  const names = new Intl.ListFormat(i18n.language).format(checkoutOnly.map(({ name }) => name))

  return (
    <Card>
      {supported.length > 0 && (
        <ul className="divide-y divide-border-subtle">
          {supported.map((method) => (
            <PaymentMethodRow
              key={method.id}
              method={method}
              logoUrl={records?.data.find(({ id }) => id === method.id)?.logo_url ?? null}
              onSetUp={() => setSettingUp(method.id)}
            />
          ))}
        </ul>
      )}
      <CardFooter
        className={
          supported.length > 0
            ? 'mx-3.5 justify-between gap-3 py-3'
            : 'mx-3.5 justify-between gap-3 border-t-0 py-3'
        }
      >
        <p className="text-base text-muted-foreground">
          {methods.length === 0
            ? t(`${KEY}.empty`)
            : checkoutOnly.length > 0 && t(`${KEY}.checkout_only`, { names })}
        </p>
        <Button asChild size="sm" variant="ghost" className="shrink-0">
          <Link to="/$storeId/settings/payment-methods" params={{ storeId }}>
            {t(`${KEY}.manage`)}
          </Link>
        </Button>
      </CardFooter>
      {opened && <PaymentSetupSheet method={opened} onClose={() => setSettingUp(null)} />}
    </Card>
  )
}

function PaymentMethodRow({
  method,
  logoUrl,
  onSetUp,
}: {
  method: AgenticShoppingPaymentMethod
  logoUrl: string | null
  onSetUp: () => void
}) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const update = useUpdatePaymentMethod(method.id, { showValidationErrors: true })
  const enabled = method.agent_payments_enabled
  const missing = method.requirements.find(({ status }) => status === 'unmet')
  // The API refuses it too. A method already on can always be turned off.
  const blocked = !enabled && !!missing

  let statusLabel = t('admin.payment_methods.status.disabled')
  if (missing) statusLabel = t('admin.pages.settings.agentic_shopping.status.needs_action')
  else if (enabled) statusLabel = t('admin.integrations.status.active')

  return (
    <ProviderRow
      data-payment-method={method.name}
      name={method.name}
      logoUrl={logoUrl}
      status={missing ? 'inactive' : enabled ? 'active' : 'not_connected'}
      statusLabel={statusLabel}
      details={
        <p className="text-base text-muted-foreground">
          {missing ? requirementText(missing) : t(`${KEY}.${enabled ? 'offered' : 'ready'}`)}
        </p>
      }
      actions={
        <>
          <Switch
            aria-label={t(`${KEY}.switch_label`, { name: method.name })}
            checked={update.isPending ? !enabled : enabled}
            disabled={
              !permissions.can('update', Subject.PaymentMethod) || blocked || update.isPending
            }
            onCheckedChange={(checked) => update.mutate({ agent_payments_enabled: checked })}
          />
          <Button
            size="sm"
            variant={missing ? 'default' : 'outline'}
            aria-label={`${t(`${KEY}.set_up`)}: ${method.name}`}
            onClick={onSetUp}
          >
            {t(`${KEY}.set_up`)}
          </Button>
        </>
      }
    />
  )
}

/** What the provider still needs, then a test payment to see that it works. */
function PaymentSetupSheet({
  method,
  onClose,
}: {
  method: AgenticShoppingPaymentMethod
  onClose: () => void
}) {
  const { t } = useTranslation()
  const { storeId } = useStore()
  const { permissions } = usePermissions()
  const canUpdate = permissions.can('update', Subject.PaymentMethod)
  const test = useTestAgentPayment(method.id)

  return (
    <Sheet open onOpenChange={(open) => !open && onClose()}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t(`${KEY}.sheet_title`, { name: method.name })}</SheetTitle>
          <SheetDescription>{t(`${KEY}.sheet_description`)}</SheetDescription>
        </SheetHeader>
        <div className="flex flex-1 flex-col gap-6 overflow-y-auto p-4">
          {method.requirements.length > 0 && (
            <section className="flex flex-col gap-3">
              <h3 className="font-semibold text-base">{t(`${KEY}.checklist`)}</h3>
              <RequirementList requirements={method.requirements} />
            </section>
          )}
          {canUpdate && (
            <section className="flex flex-col items-start gap-3">
              <div className="flex flex-col gap-1">
                <h3 className="font-semibold text-base">{t(`${KEY}.test_title`)}</h3>
                <p className="text-base text-muted-foreground">{t(`${KEY}.test_help`)}</p>
              </div>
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
              <TestOutcome test={test} />
            </section>
          )}
        </div>
        <SheetFooter>
          <Button asChild variant="outline">
            <Link
              to="/$storeId/settings/payment-methods"
              params={{ storeId }}
              search={{ edit: method.id }}
            >
              {t(`${KEY}.edit_method`)}
            </Link>
          </Button>
          <Button type="button" onClick={onClose}>
            {t('admin.actions.done')}
          </Button>
        </SheetFooter>
      </SheetContent>
    </Sheet>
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
