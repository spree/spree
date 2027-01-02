import type { CurrencyCode } from '@spree/core'
import {
  CurrencySelect,
  calendarDay,
  counterFilters,
  DetailList,
  OperationsCard,
  PageHeader,
  presetDateRange,
  progressPercentage,
  ReadRow,
  ReportSkeleton,
  Subject,
  TimeSeriesChart,
  usePermissions,
} from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
  cn,
  type DateRange,
  DateRangePicker,
  Progress,
  StatusBadge,
} from '@spree/dashboard-ui'
import { ChevronRightIcon } from '@spree/dashboard-ui/icons'
import type { DashboardCounter, Profile } from '@spree/seller-sdk'
import { useQuery } from '@tanstack/react-query'
import { Link, type LinkProps, useParams } from '@tanstack/react-router'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { sellerClient } from '../api-client'
import { CenteredMessage } from '../components/centered-message'
import { useDashboardCounters, useSales } from '../hooks/use-dashboard'
import { useProfile } from '../hooks/use-profile'
import { useStoreTimezone } from '../hooks/use-store-timezone'

/** The headline figures, in tile order. */
const SALES_METRICS = [
  { name: 'total_sales', format: 'money' },
  { name: 'orders', format: 'integer' },
  { name: 'average_order_value', format: 'money' },
  { name: 'units_sold', format: 'integer' },
  { name: 'customers', format: 'integer' },
] as const

const COUNTER_ROUTES = {
  orders: '/$sellerId/orders',
  returns: '/$sellerId/returns',
  exchanges: '/$sellerId/exchanges',
  claims: '/$sellerId/claims',
} as const

function counterLink({ link }: DashboardCounter, sellerId: string): LinkProps | undefined {
  const to = COUNTER_ROUTES[link?.resource as keyof typeof COUNTER_ROUTES]
  if (!link || !to) return undefined

  return { to, params: { sellerId }, search: { filters: counterFilters(link) } }
}

/**
 * Where a seller lands: what is left to set up, how sales are going, what is
 * waiting on them, and how they stand with the marketplace.
 */
export function HomePage() {
  const { t } = useTranslation()
  const { data: profile, isLoading } = useProfile()

  if (isLoading) return <CenteredMessage>{t('common.loading')}</CenteredMessage>
  if (!profile) return <CenteredMessage>{t('common.error')}</CenteredMessage>

  return <Home profile={profile} />
}

function Home({ profile }: { profile: Profile }) {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const { permissions } = usePermissions()
  const timezone = useStoreTimezone()
  // The days a period covers are the marketplace's, wherever the seller is.
  const [dateRange, setDateRange] = useState<DateRange>(() =>
    presetDateRange('last_30_days', timezone),
  )
  const [currency, setCurrency] = useState<CurrencyCode>(profile.default_currency)

  // Sales are read off orders, so a teammate who may not see orders is shown
  // the rest of the page.
  const canReadSales =
    permissions.can('read', Subject.Order) && permissions.can('read', 'dashboard')
  const sales = useSales(
    {
      since: calendarDay(dateRange.from),
      until: calendarDay(dateRange.to),
      currency,
    },
    { enabled: canReadSales },
  )
  const counters = useDashboardCounters({ enabled: canReadSales })

  return (
    <div className="flex flex-col gap-6">
      <PageHeader
        title={t('home.title', { name: profile.name })}
        subtitle={t('home.subtitle')}
        actions={
          canReadSales && (
            <>
              {profile.supported_currencies.length > 1 && (
                <CurrencySelect
                  id="home-currency"
                  triggerSize="sm"
                  options={profile.supported_currencies}
                  value={currency}
                  onChange={setCurrency}
                  searchPlaceholder={t('admin.pages.home.currency.search')}
                />
              )}
              <DateRangePicker value={dateRange} onChange={setDateRange} timezone={timezone} />
            </>
          )
        }
      />

      <SetupCard />

      {canReadSales &&
        (sales.data ? (
          // The last period's figures stay up while the next loads, faded so they
          // are not read as the new one's.
          <div
            aria-busy={sales.isPlaceholderData}
            className={cn('transition-opacity', sales.isPlaceholderData && 'opacity-50')}
          >
            <TimeSeriesChart
              metrics={SALES_METRICS.map((metric) => ({
                ...metric,
                label: t(`home.metrics.${metric.name}`),
                derived: false,
              }))}
              result={sales.data}
              dimension="completed_at"
              grain="day"
              compare
            />
          </div>
        ) : sales.error ? (
          <Card>
            <CardContent>
              <p className="text-base text-muted-foreground">{t('home.sales_failed')}</p>
            </CardContent>
          </Card>
        ) : (
          <ReportSkeleton />
        ))}

      <div className="grid items-start gap-6 lg:grid-cols-5">
        {canReadSales && (
          <OperationsCard
            counters={counters.data?.counters}
            failed={!!counters.error}
            linkFor={(counter) => counterLink(counter, sellerId)}
            className="lg:col-span-3"
          />
        )}
        <AccountCard
          profile={profile}
          className={canReadSales ? 'lg:col-span-2' : 'lg:col-span-5'}
        />
      </div>
    </div>
  )
}

/**
 * Setup leads while it is unfinished: until a seller is approved it is what
 * matters most. It goes once done rather than sitting at 100% forever.
 */
function SetupCard() {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const { data: onboarding } = useQuery({
    queryKey: ['seller', sellerId, 'onboarding'],
    queryFn: () => sellerClient().onboarding.get(),
  })
  const progress = onboarding?.progress
  if (!progress || progress.total === 0 || progress.done === progress.total) return null

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('home.setup_title')}</CardTitle>
        <CardDescription>
          {t('home.setup_description', { done: progress.done, total: progress.total })}
        </CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        <Progress value={progressPercentage(progress)} />
        <div>
          <Button size="sm" asChild>
            <Link to="/$sellerId/onboarding" params={{ sellerId }}>
              {t('home.setup_cta')}
              <ChevronRightIcon className="size-4" />
            </Link>
          </Button>
        </div>
      </CardContent>
    </Card>
  )
}

/** How this seller stands with the marketplace. */
function AccountCard({ profile, className }: { profile: Profile; className: string }) {
  const { t } = useTranslation()
  const { sellerId } = useParams({ from: '/_authenticated/$sellerId' })
  const { data: team } = useQuery({
    queryKey: ['seller', sellerId, 'team'],
    queryFn: () => sellerClient().team.list(),
  })

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>{t('home.account_title')}</CardTitle>
        <CardDescription>
          {profile.sellable ? t('home.selling_yes') : t('home.selling_no')}
        </CardDescription>
      </CardHeader>
      <CardContent>
        <DetailList>
          <ReadRow label={t('home.status')}>
            <StatusBadge status={profile.status} />
          </ReadRow>
          <ReadRow label={t('home.products')}>{profile.products_count}</ReadRow>
          <ReadRow label={t('home.team')}>{team?.data?.length ?? '—'}</ReadRow>
        </DetailList>
      </CardContent>
    </Card>
  )
}
