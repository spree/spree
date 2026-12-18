import type { PaymentMethod, PaymentMethodRule, PaymentMethodType } from '@spree/admin-sdk'
import { Subject, usePermissions } from '@spree/dashboard-core'
import {
  Alert,
  AlertDescription,
  AlertTitle,
  Badge,
  Button,
  Card,
  CardFooter,
  cn,
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
  Switch,
} from '@spree/dashboard-ui'
import { PlusIcon, TriangleAlertIcon } from '@spree/dashboard-ui/icons'
import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { useUpdatePaymentMethod } from '../../../hooks/use-payment-methods'
import { isTestGateway } from '../../../schemas/payment-method'
import { IntegrationLogo } from '../integrations/integration-card'
import { PaymentMethodConditionsSummary } from '../payment-method-editors/payment-method-conditions'
import { paymentProviderLabel } from '../payment-method-editors/payment-method-sheets'

type MethodStatus = 'active' | 'inactive' | 'not_connected'

/**
 * Payment methods set up on this store, then the providers that can be.
 * Providers and manual methods share it so both read the same. Test gateways
 * go last, so a real provider is read first.
 *
 * Pass `onAddAccount` to list each provider's accounts in a card of their
 * own, which offers another account of it at its foot. A test gateway never
 * does: a second simulated account has nothing to tell apart.
 */
export function PaymentMethodList({
  methods,
  available = [],
  onConfigure,
  onSetUp,
  addAccountTypes = [],
  onAddAccount,
}: {
  methods: PaymentMethod[]
  available?: PaymentMethodType[]
  onConfigure: (id: string) => void
  onSetUp?: (type: string) => void
  addAccountTypes?: PaymentMethodType[]
  onAddAccount?: (type: string) => void
}) {
  const { t } = useTranslation()
  const testLast = <T,>(rows: T[], type: (row: T) => string) =>
    [...rows].sort((a, b) => Number(isTestGateway(type(a))) - Number(isTestGateway(type(b))))
  const rows = testLast(methods, (method) => method.type)
  const installed = (group: PaymentMethod[]) =>
    group.map((method) => (
      <InstalledMethodRow
        key={method.id}
        method={method}
        onConfigure={() => onConfigure(method.id)}
      />
    ))
  const availableRows = testLast(available, (type) => type.type).map((type) => (
    <AvailableProviderRow key={type.type} type={type} onSetUp={() => onSetUp?.(type.type)} />
  ))

  if (!onAddAccount) {
    return (
      <MethodCard>
        {installed(rows)}
        {availableRows}
      </MethodCard>
    )
  }

  const byProvider = new Map<string, PaymentMethod[]>()
  for (const method of rows)
    byProvider.set(method.type, [...(byProvider.get(method.type) ?? []), method])
  return (
    <div className="flex flex-col gap-3">
      {[...byProvider].map(([type, group]) => {
        const canAdd =
          !isTestGateway(type) && addAccountTypes.some((addable) => addable.type === type)
        const overlap = overlappingAccounts(group)
        return (
          <MethodCard
            key={type}
            provider={type}
            notice={
              overlap && (
                <Alert variant="warning">
                  <TriangleAlertIcon />
                  <AlertTitle>
                    {t('admin.pages.settings.payments.overlap_warning.title', {
                      first: overlap[0].name,
                      second: overlap[1].name,
                    })}
                  </AlertTitle>
                  <AlertDescription>
                    {t('admin.pages.settings.payments.overlap_warning.description', {
                      provider: paymentProviderLabel(type),
                    })}
                  </AlertDescription>
                </Alert>
              )
            }
            footer={
              canAdd && (
                <CardFooter className="mx-0 px-3.5 py-3">
                  <Button variant="outline" size="sm" onClick={() => onAddAccount(type)}>
                    <PlusIcon className="size-4" />
                    {t('admin.pages.settings.payments.add_another_account', {
                      provider: paymentProviderLabel(type),
                    })}
                  </Button>
                </CardFooter>
              )
            }
          >
            {installed(group)}
          </MethodCard>
        )
      })}
      {availableRows.length > 0 && <MethodCard>{availableRows}</MethodCard>}
    </div>
  )
}

/**
 * The first two accounts of one provider that checkout could offer side by
 * side: both active on the storefront, with markets in common. A method with
 * any other condition that picks something is left out, as that condition may
 * still keep the two apart. Needs the methods' rules, so returns nothing when
 * they weren't loaded.
 */
export function overlappingAccounts(
  group: PaymentMethod[],
): [PaymentMethod, PaymentMethod] | undefined {
  // A condition that picks nothing, such as a channel condition with no
  // channels or a company condition open to every buyer, doesn't limit the method.
  const picksNothing = (rule: PaymentMethodRule) =>
    Object.values(rule.preferences ?? {}).every((value) =>
      Array.isArray(value)
        ? value.length === 0
        : value === false ||
          (typeof value === 'object' && value !== null && Object.keys(value).length === 0),
    )
  // A method without a market rule, or with no markets picked, is offered in every market.
  const offered = group.flatMap((method) => {
    if (!method.active || !method.storefront_visible || !method.rules) return []
    if (!method.rules.every((rule) => rule.type === 'market_rule' || picksNothing(rule))) return []
    const ids = method.rules.find((rule) => rule.type === 'market_rule')?.preferences?.market_ids as
      | string[]
      | undefined
    return [{ method, markets: ids?.length ? ids : null }]
  })
  for (const [index, first] of offered.entries()) {
    for (const second of offered.slice(index + 1)) {
      const a = first.markets
      const b = second.markets
      if (!a || !b || a.some((id) => b.includes(id))) return [first.method, second.method]
    }
  }
}

function MethodCard({
  provider,
  notice,
  footer,
  children,
}: {
  provider?: string
  notice?: ReactNode
  footer?: ReactNode
  children: ReactNode
}) {
  return (
    <Card data-provider={provider}>
      {notice && <div className="px-3.5 pt-3">{notice}</div>}
      <ul className="divide-y divide-border-subtle">{children}</ul>
      {footer}
    </Card>
  )
}

function InstalledMethodRow({
  method,
  onConfigure,
}: {
  method: PaymentMethod
  onConfigure: () => void
}) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const updateMutation = useUpdatePaymentMethod(method.id, { showValidationErrors: true })
  const description = method.description !== method.name ? method.description : null

  return (
    <MethodRow
      name={method.name}
      logoUrl={method.logo_url}
      status={method.active ? 'active' : 'inactive'}
      description={description}
      badges={
        <>
          {isTestGateway(method.type) && <TestGatewayBadge />}
          {method.preferences?.test_mode === true && (
            <Badge variant="warning">{t('admin.integrations.test_mode')}</Badge>
          )}
          {!method.storefront_visible && (
            <Badge variant="outline">{t('admin.payment_methods.storefront.admin_only')}</Badge>
          )}
        </>
      }
      details={
        method.storefront_visible && <PaymentMethodConditionsSummary rules={method.rules ?? []} />
      }
      actions={
        <>
          <Switch
            checked={updateMutation.isPending ? !method.active : method.active}
            disabled={!permissions.can('update', Subject.PaymentMethod) || updateMutation.isPending}
            aria-label={t('admin.integrations.toggle_label', { name: method.name })}
            onCheckedChange={(active) => updateMutation.mutate({ active })}
          />
          <Button variant="outline" size="sm" onClick={onConfigure}>
            {t('admin.integrations.configure_cta')}
          </Button>
        </>
      }
    />
  )
}

function AvailableProviderRow({ type, onSetUp }: { type: PaymentMethodType; onSetUp: () => void }) {
  const { t } = useTranslation()

  return (
    <MethodRow
      name={type.label}
      logoUrl={type.logo_url}
      status="not_connected"
      description={type.description}
      badges={isTestGateway(type.type) ? <TestGatewayBadge /> : null}
      actions={
        <Button size="sm" onClick={onSetUp}>
          {t('admin.integrations.connect_cta')}
        </Button>
      }
    />
  )
}

function TestGatewayBadge() {
  const { t } = useTranslation()
  return <Badge variant="warning">{t('admin.pages.settings.payments.test_gateway')}</Badge>
}

function MethodRow({
  name,
  logoUrl,
  status,
  description,
  badges,
  details,
  actions,
}: {
  name: string
  logoUrl: string | null
  status: MethodStatus
  description?: string | null
  badges?: ReactNode
  /** Shown under the description, such as the method's conditions. */
  details?: ReactNode
  actions: ReactNode
}) {
  const { t } = useTranslation()
  const statusLabel = {
    active: t('admin.integrations.status.active'),
    inactive: t('admin.payment_methods.status.disabled'),
    not_connected: t('admin.integrations.status.not_connected'),
  }[status]

  return (
    <li data-payment-method={name}>
      <Item className="flex-nowrap gap-3 rounded-none border-0 px-3.5 py-3">
        <ItemMedia>
          <IntegrationLogo name={name} logoUrl={logoUrl} />
        </ItemMedia>
        <ItemContent className="min-w-0">
          <ItemTitle className="flex-wrap">
            {name}
            <span className="flex items-center gap-1.5 font-normal text-muted-foreground text-xs">
              <span
                aria-hidden
                className={cn(
                  'size-1.5 shrink-0 rounded-full',
                  status === 'active' && 'bg-success',
                  status === 'inactive' && 'bg-warning',
                  status === 'not_connected' && 'bg-muted-foreground/40',
                )}
              />
              {statusLabel}
            </span>
            {badges}
          </ItemTitle>
          {description && <ItemDescription className="line-clamp-1">{description}</ItemDescription>}
          {details}
        </ItemContent>
        <ItemActions className="shrink-0 gap-3">{actions}</ItemActions>
      </Item>
    </li>
  )
}
