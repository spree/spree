import type { AgenticShoppingGuide, AgenticShoppingStep, Store } from '@spree/admin-sdk'
import { PageHeader, Subject, usePermissions, useStore } from '@spree/dashboard-core'
import {
  Alert,
  AlertDescription,
  Button,
  Card,
  CardContent,
  CardFooter,
  CopyableValue,
  CopyToClipboardButton,
  ErrorState,
  ExternalLink,
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
  RelativeTime,
  Skeleton,
} from '@spree/dashboard-ui'
import { Loader2Icon, TriangleAlertIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, Link } from '@tanstack/react-router'
import { type ReactNode, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { PaymentStep } from '../../../../components/spree/agentic-shopping/payment-step'
import { requirementText } from '../../../../components/spree/agentic-shopping/requirements'
import { ShopperInformationStep } from '../../../../components/spree/agentic-shopping/shopper-information-step'
import { StepSection } from '../../../../components/spree/agentic-shopping/step-section'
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
    <div className="flex flex-col gap-8">
      <PageHeader
        title={t(`${KEY}.title`)}
        description={t(`${KEY}.description`)}
        docsPath="settings/agentic-shopping"
      />

      {guide && store ? (
        guide.steps.map((step) => (
          <StepSection key={step.key} step={step}>
            <StepBody step={step} guide={guide} store={store} />
          </StepSection>
        ))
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
  const canCreateKey = permissions.can('create', Subject.ApiKey)

  return (
    <>
      <Card>
        {address ? (
          <>
            <CardContent className="flex flex-col gap-4">
              {step.requirements.map((requirement) => (
                <Alert key={requirement.code} variant="warning">
                  <TriangleAlertIcon />
                  <AlertDescription>
                    {requirement.url ? (
                      <ExternalLink href={requirement.url}>
                        {requirementText(requirement)}
                      </ExternalLink>
                    ) : (
                      requirementText(requirement)
                    )}{' '}
                    {requirement.code === 'storefront_key_not_server_side' && canCreateKey && (
                      <Link to="/$storeId/settings/api-keys" params={{ storeId }}>
                        {t(`${KEY}.steps.storefront.api_keys`)}
                      </Link>
                    )}
                  </AlertDescription>
                </Alert>
              ))}
              <CopyableValue
                label={t(`${KEY}.steps.storefront.address`)}
                help={t(`${KEY}.steps.storefront.address_help`)}
                value={address}
                copyLabel={t(`${KEY}.steps.storefront.copy`)}
              />
            </CardContent>
            <CardFooter className="flex-wrap justify-between gap-3 py-3">
              <span className="text-base text-muted-foreground">
                {t(`${KEY}.steps.storefront.checked`)} <RelativeTime iso={guide.checked_at} />
              </span>
              <div className="flex items-center gap-2">
                <Button
                  size="sm"
                  variant="ghost"
                  disabled={check.isPending}
                  onClick={() => check.mutate()}
                >
                  {check.isPending && <Loader2Icon className="size-4 animate-spin" />}
                  {t(`${KEY}.steps.storefront.check`)}
                </Button>
                {canConnect && (
                  <Button size="sm" variant="outline" onClick={() => setSheetOpen(true)}>
                    {t(`${KEY}.steps.storefront.change`)}
                  </Button>
                )}
              </div>
            </CardFooter>
          </>
        ) : (
          <Item className="rounded-none border-0 px-3.5 py-3">
            <ItemContent>
              {step.requirements.map((requirement) => (
                <ItemTitle key={requirement.code}>{requirementText(requirement)}</ItemTitle>
              ))}
              <ItemDescription>{t(`${KEY}.steps.storefront.connect_help`)}</ItemDescription>
            </ItemContent>
            {canConnect && (
              <ItemActions>
                <Button size="sm" onClick={() => setSheetOpen(true)}>
                  {t(`${KEY}.steps.storefront.connect`)}
                </Button>
              </ItemActions>
            )}
          </Item>
        )}
      </Card>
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

function TryItStep({ address, storeName }: { address: string | null; storeName: string }) {
  const { t } = useTranslation()
  if (!address) {
    return (
      <Card>
        <CardContent className="text-base text-muted-foreground">
          {t(`${KEY}.steps.try_it.no_address`)}
        </CardContent>
      </Card>
    )
  }

  const sample = t(`${KEY}.steps.try_it.sample`, { store: storeName })
  return (
    <Card>
      <ol className="divide-y divide-border-subtle">
        <TryItRow number={1} title={t(`${KEY}.steps.try_it.add_app`)}>
          <p>{t(`${KEY}.steps.try_it.claude`)}</p>
          <p>{t(`${KEY}.steps.try_it.chatgpt`)}</p>
        </TryItRow>
        <TryItRow
          number={2}
          title={t(`${KEY}.steps.try_it.paste`)}
          action={
            <CopyToClipboardButton
              value={address}
              size="sm"
              variant="outline"
              aria-label={t(`${KEY}.steps.storefront.copy`)}
              label={t(`${KEY}.steps.storefront.copy`)}
            />
          }
        >
          <p>{t(`${KEY}.steps.try_it.sign_in`)}</p>
        </TryItRow>
        <TryItRow
          number={3}
          title={t(`${KEY}.steps.try_it.ask`)}
          action={
            <CopyToClipboardButton
              value={sample}
              size="sm"
              variant="outline"
              aria-label={t(`${KEY}.steps.try_it.copy_sample`)}
              label={t(`${KEY}.steps.try_it.copy_sample`)}
            />
          }
        >
          <p>{sample}</p>
        </TryItRow>
      </ol>
    </Card>
  )
}

function TryItRow({
  number,
  title,
  action,
  children,
}: {
  number: number
  title: string
  action?: ReactNode
  children: ReactNode
}) {
  return (
    <li>
      <Item className="items-start gap-3 rounded-none border-0 px-3.5 py-3">
        <ItemMedia>
          <span
            aria-hidden
            className="flex size-5 items-center justify-center rounded-full bg-accent-strong font-medium text-xs"
          >
            {number}
          </span>
        </ItemMedia>
        <ItemContent className="min-w-0">
          <ItemTitle>{title}</ItemTitle>
          <div className="flex flex-col gap-1 text-base text-muted-foreground">{children}</div>
        </ItemContent>
        {action && <ItemActions className="self-center">{action}</ItemActions>}
      </Item>
    </li>
  )
}
