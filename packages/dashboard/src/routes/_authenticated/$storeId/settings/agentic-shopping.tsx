import type { AgenticShoppingGuide, AgenticShoppingStep, Store } from '@spree/admin-sdk'
import { PageHeader, Subject, usePermissions, useStore } from '@spree/dashboard-core'
import {
  Accordion,
  AccordionContent,
  AccordionItem,
  AccordionTrigger,
  Button,
  Card,
  CopyableValue,
  ErrorState,
  RelativeTime,
  Skeleton,
  StepIcon,
} from '@spree/dashboard-ui'
import { Loader2Icon } from '@spree/dashboard-ui/icons'
import { createFileRoute, Link } from '@tanstack/react-router'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { PaymentStep } from '../../../../components/spree/agentic-shopping/payment-step'
import {
  GuideStatus,
  RequirementList,
  requirementText,
} from '../../../../components/spree/agentic-shopping/requirements'
import { StorefrontConnectSheet } from '../../../../components/spree/storefront-connect-sheet'
import {
  useAgenticShoppingGuide,
  useCheckAgentAddress,
} from '../../../../hooks/use-agentic-shopping'
import { useStoreSettings } from '../../../../hooks/use-store-settings'

export const Route = createFileRoute('/_authenticated/$storeId/settings/agentic-shopping')({
  component: AgenticShoppingPage,
})

const KEY = 'admin.pages.settings.agentic_shopping'

function AgenticShoppingPage() {
  const { t } = useTranslation()
  const { storeId } = useStore()
  const { permissions } = usePermissions()
  const guideQuery = useAgenticShoppingGuide()
  const storeQuery = useStoreSettings()
  const guide = guideQuery.data
  const store = storeQuery.data
  const error = guideQuery.error ?? storeQuery.error
  const retry = () => {
    if (guideQuery.error) void guideQuery.refetch()
    if (storeQuery.error) void storeQuery.refetch()
  }

  return (
    <div className="flex flex-col gap-6">
      <PageHeader
        title={t(`${KEY}.title`)}
        description={t(`${KEY}.description`)}
        docsPath="settings/agentic-shopping"
      />

      {guide && store ? (
        <Steps guide={guide} store={store} />
      ) : error ? (
        <ErrorState error={error} onRetry={retry} />
      ) : (
        <Skeleton className="h-72 w-full" />
      )}

      {permissions.can('read', Subject.OauthApplication) && (
        <p className="text-base text-muted-foreground">
          {t(`${KEY}.ai_agents_hint`)}{' '}
          <Link to="/$storeId/settings/ai-agents" params={{ storeId }} className="link">
            {t(`${KEY}.ai_agents_link`)}
          </Link>
        </p>
      )}
    </div>
  )
}

function Steps({ guide, store }: { guide: AgenticShoppingGuide; store: Store }) {
  const { t } = useTranslation()
  // Opens on the first step to act on, and stays there while its status changes.
  const [open, setOpen] = useState<string[]>(() => [
    guide.steps.find((step) => step.status === 'needs_action')?.key ?? 'try_it',
  ])

  return (
    <Card className="overflow-hidden">
      <Accordion value={open} onValueChange={(value) => setOpen(value as string[])}>
        {guide.steps.map((step) => (
          <AccordionItem key={step.key} value={step.key} data-step={step.key}>
            <AccordionTrigger>
              <StepIcon status={step.status === 'done' ? 'done' : 'todo'} className="size-5" />
              <span className={step.status === 'done' ? 'text-muted-foreground' : undefined}>
                {t(`${KEY}.steps.${step.key}.title`)}
              </span>
              {step.key !== 'try_it' && <GuideStatus status={step.status} />}
            </AccordionTrigger>
            <AccordionContent className="flex flex-col items-start gap-3 ps-12">
              <p className="text-base text-muted-foreground">
                {t(`${KEY}.steps.${step.key}.description`)}
              </p>
              <StepBody step={step} guide={guide} store={store} />
            </AccordionContent>
          </AccordionItem>
        ))}
      </Accordion>
    </Card>
  )
}

function StepBody({
  step,
  guide,
  store,
}: {
  step: AgenticShoppingStep
  guide: AgenticShoppingGuide
  store: Store
}) {
  switch (step.key) {
    case 'storefront':
      return <StorefrontStep step={step} guide={guide} store={store} />
    case 'shopper_information':
      return <ShopperInformationStep step={step} />
    case 'payment':
      return <PaymentStep methods={guide.payment_methods} />
    case 'try_it':
      return <TryItStep address={guide.agent_address} storeName={store.name} />
  }
}

/** Connects the storefront, then shows where agents reach the store through it. */
function StorefrontStep({
  step,
  guide,
  store,
}: {
  step: AgenticShoppingStep
  guide: AgenticShoppingGuide
  store: Store
}) {
  const { t } = useTranslation()
  const { storeId } = useStore()
  const { permissions } = usePermissions()
  const check = useCheckAgentAddress()
  const [sheetOpen, setSheetOpen] = useState(false)
  const address = guide.agent_address
  // Saving the URL also allows its origin, which only an admin may do.
  const canConnect = permissions.can('manage', Subject.All)
  const needsKey =
    permissions.can('create', Subject.ApiKey) &&
    step.requirements.some(({ code }) => code === 'storefront_key_not_server_side')

  return (
    <>
      {address && (
        <div className="w-full max-w-xl">
          <AgentAddress address={address} help={t(`${KEY}.steps.storefront.address_help`)} />
        </div>
      )}
      <div role="status">
        {step.status === 'done' ? (
          <p className="text-base">{t(`${KEY}.steps.storefront.ready`)}</p>
        ) : (
          <RequirementList requirements={step.requirements} />
        )}
      </div>
      {needsKey && (
        <Button asChild size="sm">
          <Link to="/$storeId/settings/api-keys" params={{ storeId }}>
            {t(`${KEY}.steps.storefront.api_keys`)}
          </Link>
        </Button>
      )}
      <div className="flex flex-wrap items-center gap-3">
        {canConnect && (
          <Button
            size="sm"
            variant={address ? 'outline' : 'default'}
            onClick={() => setSheetOpen(true)}
          >
            {t(`${KEY}.steps.storefront.${address ? 'change' : 'connect'}`)}
          </Button>
        )}
        {address && (
          <>
            <Button
              size="sm"
              variant="outline"
              disabled={check.isPending}
              onClick={() => check.mutate()}
            >
              {check.isPending && <Loader2Icon className="size-4 animate-spin" />}
              {t(`${KEY}.steps.storefront.check`)}
            </Button>
            <span className="text-muted-foreground text-sm">
              {t(`${KEY}.steps.storefront.checked`)} <RelativeTime iso={guide.checked_at} />
            </span>
          </>
        )}
      </div>
      {permissions.can('read', Subject.DataFeed) && (
        <p className="text-base text-muted-foreground">
          {t(`${KEY}.steps.storefront.product_feeds_hint`)}{' '}
          <Link to="/$storeId/settings/product-feeds" params={{ storeId }} className="link">
            {t(`${KEY}.steps.storefront.product_feeds_link`)}
          </Link>
        </p>
      )}
      <StorefrontConnectSheet store={store} open={sheetOpen} onOpenChange={setSheetOpen} />
    </>
  )
}

function ShopperInformationStep({ step }: { step: AgenticShoppingStep }) {
  const { t } = useTranslation()
  const { storeId } = useStore()
  const rows = [
    {
      key: 'policies',
      to: '/$storeId/settings/policies',
      missing: step.requirements.find(({ code }) => code === 'policies_missing'),
    },
    {
      key: 'delivery_methods',
      to: '/$storeId/settings/delivery-profiles',
      missing: step.requirements.find(({ code }) => code === 'delivery_methods_missing'),
    },
  ] as const

  return (
    <ul className="flex flex-col gap-2 text-base">
      {rows.map(({ key, to, missing }) => (
        <li key={key} className="flex items-center gap-2">
          <StepIcon status={missing ? 'todo' : 'done'} />
          <Link to={to} params={{ storeId }} className="link">
            {t(`${KEY}.steps.shopper_information.${key}`)}
          </Link>
          {missing ? (
            <span className="text-muted-foreground">{requirementText(missing)}</span>
          ) : (
            <span className="sr-only">({t(`${KEY}.status.done`)})</span>
          )}
        </li>
      ))}
    </ul>
  )
}

function TryItStep({ address, storeName }: { address: string | null; storeName: string }) {
  const { t } = useTranslation()
  if (!address) return <p className="text-base">{t(`${KEY}.steps.try_it.no_address`)}</p>

  return (
    <div className="flex w-full max-w-xl flex-col gap-4">
      <ul className="flex list-disc flex-col gap-2 ps-5 text-base">
        <li>{t(`${KEY}.steps.try_it.claude`)}</li>
        <li>{t(`${KEY}.steps.try_it.chatgpt`)}</li>
      </ul>
      <p className="text-base">{t(`${KEY}.steps.try_it.paste`)}</p>
      <AgentAddress address={address} />
      <CopyableValue
        label={t(`${KEY}.steps.try_it.ask`)}
        value={t(`${KEY}.steps.try_it.sample`, { store: storeName })}
        copyLabel={t(`${KEY}.steps.try_it.copy_sample`)}
      />
    </div>
  )
}

function AgentAddress({ address, help }: { address: string; help?: string }) {
  const { t } = useTranslation()
  return (
    <CopyableValue
      label={t(`${KEY}.steps.storefront.address`)}
      help={help}
      value={address}
      copyLabel={t(`${KEY}.steps.storefront.copy`)}
    />
  )
}
