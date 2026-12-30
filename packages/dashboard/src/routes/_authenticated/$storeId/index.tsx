import type { DashboardCounter, DashboardCounters, ReportingQuery } from '@spree/admin-sdk'
import { SpreeError } from '@spree/admin-sdk'
import type { CurrencyCode } from '@spree/core'
import {
  Can,
  CurrencySelect,
  PageHeader,
  resolveDatePreset,
  Subject,
  usePermissions,
  useStore,
} from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardContent,
  CardDescription,
  CardFooter,
  CardHeader,
  CardTitle,
  cn,
  type DateRange,
  DateRangePicker,
  Empty,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  Item,
  ItemActions,
  ItemContent,
  ItemMedia,
  ItemTitle,
  ProductIdentity,
  Progress,
  ScrollArea,
  Skeleton,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableHeaderRow,
  TableRow,
  Tabs,
  TabsList,
  TabsTrigger,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from '@spree/dashboard-ui'
import {
  ArrowLeftRightIcon,
  ChartColumnIcon,
  ChevronRightIcon,
  CircleCheckIcon,
  CircleDotIcon,
  CreditCardIcon,
  PackageXIcon,
  RotateCcwIcon,
  ShieldAlertIcon,
  TriangleAlertIcon,
  TruckIcon,
} from '@spree/dashboard-ui/icons'
import { createFileRoute, Link, type LinkProps } from '@tanstack/react-router'
import { format, parse } from 'date-fns'
import type { CSSProperties, ReactNode } from 'react'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { ALL_CHANNELS, ChannelSelect } from '../../../components/spree/channel-select'
import { GrowthBadge } from '../../../components/spree/reporting/growth-badge'
import { metricNumberForChart } from '../../../components/spree/reporting/metric-numbers'
import {
  DimensionLabel,
  ReportSkeleton,
  resolveMetrics,
  sharePercent,
  TimeSeriesChart,
} from '../../../components/spree/reporting/report-view'
import { useDashboardCounters } from '../../../hooks/use-dashboard-counters'
import {
  entityDimension,
  metaString,
  useReportingQuery,
  useReportingSchema,
} from '../../../hooks/use-reporting'
import { useSavedReportByName } from '../../../hooks/use-saved-reports'

export const Route = createFileRoute('/_authenticated/$storeId/')({
  component: DashboardPage,
})

// The five headline metrics, in tile order; labels come from the reporting schema.
const CHART_METRICS = ['total_sales', 'orders', 'average_order_value', 'units_sold', 'customers']

function DashboardPage() {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const { timezone, currencies, defaultCurrency } = useStore()
  // Seeded on the store's calendar, not the browser's, and sent as bare dates
  // so the server widens both edges to the store's whole day.
  const [dateRange, setDateRange] = useState<DateRange>(() => {
    const preset = resolveDatePreset('last_30_days', timezone)
    return {
      from: parse(preset.from as string, 'yyyy-MM-dd', new Date()),
      to: parse(preset.to as string, 'yyyy-MM-dd', new Date()),
    }
  })
  const [channelId, setChannelId] = useState<string>(ALL_CHANNELS)
  // Undefined until the merchant picks one, so the store's default applies as
  // soon as it loads rather than being frozen at the empty first render.
  const [pickedCurrency, setPickedCurrency] = useState<CurrencyCode>()
  const currency = pickedCurrency ?? defaultCurrency

  // Mirror the server's member-level authorization (Query#required_subjects):
  // widgets whose dimensions the role cannot read are hidden instead of
  // rendering 403-fed skeletons. UX only — the API enforces regardless.
  const rankingTabs: RankingTab[] = [
    ...(permissions.can('read', Subject.Customer) ? (['customers'] as const) : []),
    ...(permissions.can('read', Subject.Category) ? (['categories'] as const) : []),
    ...(permissions.can('read', Subject.Company) ? (['companies'] as const) : []),
    ...(permissions.can('read', Subject.Seller) ? (['sellers'] as const) : []),
  ]

  const channelParam = channelId === ALL_CHANNELS ? undefined : channelId
  // Shared by every widget query — the switcher and date range scope the whole screen.
  const scope: Pick<ReportingQuery, 'time_range' | 'filters' | 'currency'> = {
    time_range: {
      since: format(dateRange.from, 'yyyy-MM-dd'),
      until: format(dateRange.to, 'yyyy-MM-dd'),
    },
    // Money metrics are summed in one currency, never converted — a store
    // selling in several would otherwise read only its default one, with
    // nothing on screen saying so.
    ...(currency ? { currency } : {}),
    ...(channelParam
      ? { filters: [{ dimension: 'channel', op: 'eq' as const, value: channelParam }] }
      : {}),
  }

  const overviewQuery: ReportingQuery = {
    metrics: CHART_METRICS,
    dimensions: [{ name: 'completed_at', grain: 'day' }],
    compare: 'previous_period',
    ...scope,
  }
  // Placeholder data is the previous channel's or period's result; showing it
  // under the new scope's heading would misattribute the figures.
  const {
    data: overviewData,
    error: overviewError,
    isPlaceholderData: overviewIsStale,
  } = useReportingQuery(overviewQuery)
  const overview = overviewIsStale ? undefined : overviewData
  const { data: schema } = useReportingSchema()
  const chartMetrics = schema
    ? resolveMetrics(CHART_METRICS, schema)
    : CHART_METRICS.map((name) => ({ name, label: name, format: 'decimal', derived: false }))

  const { data: counters, error: countersError } = useDashboardCounters(channelParam)

  // The toolbar stays mounted while a new range loads. Swapping the whole
  // page for a skeleton remounted the picker and reset its trigger to
  // "Last 30 days" even though the query had already moved.
  return (
    <div className="flex flex-col gap-6">
      {/* The shared page header, so the range and channel stay in reach
          while the widgets scroll under it. */}
      <PageHeader
        title={t('admin.pages.home.title')}
        description={t('admin.pages.home.subtitle')}
        actions={
          <>
            {/* Scopes order-derived metrics to one channel; stock counts stay store-wide. */}
            <ChannelSelect
              allOption
              triggerClassName="min-w-40"
              value={channelId}
              onChange={setChannelId}
            />
            {/* Only worth a control when there is a choice to make — a
              single-currency store gets no extra chrome. */}
            {currencies.length > 1 && (
              <CurrencySelect
                id="home-currency"
                value={currency}
                onChange={setPickedCurrency}
                searchPlaceholder={t('admin.pages.home.currency.search')}
              />
            )}
            <DateRangePicker value={dateRange} onChange={setDateRange} timezone={timezone} />
          </>
        }
      />
      <ToDoCard data={counters} failed={!!countersError} channelId={channelParam} />
      {overviewError ? (
        <FiguresUnavailable error={overviewError} />
      ) : !overview ? (
        <DashboardWidgetsSkeleton />
      ) : (
        <>
          <TimeSeriesChart
            metrics={chartMetrics}
            result={overview}
            dimension="completed_at"
            grain="day"
            compare
          />
          {rankingTabs.length > 0 && <RankingsCard scope={scope} tabs={rankingTabs} />}
          <Can I="read" a={Subject.Product}>
            <TopProducts scope={scope} />
          </Can>
        </>
      )}
    </div>
  )
}

/** A role without `read_reports` (or order data) gets a 403 for the figures:
 *  say so rather than leaving the skeleton up forever. Any other failure is a
 *  plain error, not a permission problem. */
function FiguresUnavailable({ error }: { error: Error }) {
  const { t } = useTranslation()
  const forbidden = error instanceof SpreeError && error.status === 403

  return (
    <Card>
      <CardContent>
        <Empty>
          <EmptyHeader>
            <EmptyMedia variant="icon">
              <ChartColumnIcon />
            </EmptyMedia>
            <EmptyTitle>
              {forbidden ? t('admin.pages.home.unavailable.title') : t('admin.errors.generic')}
            </EmptyTitle>
            <EmptyDescription>
              {forbidden ? t('admin.pages.home.unavailable.description') : error.message}
            </EmptyDescription>
          </EmptyHeader>
        </Empty>
      </CardContent>
    </Card>
  )
}

/** One line per counter, inset so the hover reads as a rounded row like the
 *  list tables. */
const TO_DO_ROW_CLASS = 'flex-nowrap gap-3 px-2 py-2'

/** `orders_to_fulfill` reads as "Orders to fulfill" when nobody has translated
 *  it — better than a raw key for an extension's own counter. */
function humanizeKey(key: string) {
  const words = key.replace(/_/g, ' ')
  return words.charAt(0).toUpperCase() + words.slice(1)
}

/** Icons for the counters core ships. A counter an extension registers
 *  arrives with a label and a link but no icon, so it takes the fallback. */
const COUNTER_ICONS: Record<string, typeof TruckIcon> = {
  orders_to_fulfill: TruckIcon,
  payments_to_collect: CreditCardIcon,
  open_returns: RotateCcwIcon,
  open_exchanges: ArrowLeftRightIcon,
  open_claims: ShieldAlertIcon,
  low_stock_items: TriangleAlertIcon,
  out_of_stock_items: PackageXIcon,
}

/** Stock that has run out costs sales now; running low is a warning. Every
 *  other counter is a queue to work through and stays neutral. */
const COUNTER_TONES: Record<string, 'destructive' | 'warning'> = {
  out_of_stock_items: 'destructive',
  low_stock_items: 'warning',
}

const TONE_ICON_CLASS = { destructive: 'text-danger', warning: 'text-warning' } as const

/** Lists a server-declared link can land on. A resource this dashboard has
 *  no list for renders as a plain row rather than a dead link. */
const COUNTER_ROUTES = {
  orders: '/$storeId/orders',
  returns: '/$storeId/returns',
  exchanges: '/$storeId/exchanges',
  claims: '/$storeId/claims',
  products: '/$storeId/products',
  inventory: '/$storeId/inventory',
} as const

/** Only counters with work show, so the skeleton stays short. */
const TO_DO_SKELETON_ROWS = ['to-do-1', 'to-do-2']

type CounterLink = {
  to: (typeof COUNTER_ROUTES)[keyof typeof COUNTER_ROUTES]
  filters: Array<{ id: string; field: string; operator: string; value: string }>
}

/** The list a counter opens. The server declares the filter beside the count
 *  so the two cannot drift; the client only adds the channel it is viewing. */
function counterLink(
  link: DashboardCounter['link'],
  channelId: string | undefined,
): CounterLink | undefined {
  if (!link) return undefined
  const to = COUNTER_ROUTES[link.resource as keyof typeof COUNTER_ROUTES]
  if (!to) return undefined

  const filters = link.filters.map((filter) => ({ id: `home-${filter.field}`, ...filter }))
  // Order counts are channel-scoped, so their lists must be too; stock and
  // returns are store-wide and take no channel filter.
  if (channelId && link.resource === 'orders') {
    // The orders table's column key, not its ransack attribute — the filter
    // chip looks the column up by key to render "Channel is Web" rather than
    // the raw id.
    // `in`, not `eq`: a resource filter offers only `is any of` / `is none
    // of`, so an `eq` rule renders a chip labelled with the raw operator and
    // no control on the row recognises it.
    filters.push({ id: 'home-channel', field: 'channel', operator: 'in', value: channelId })
  }
  return { to, filters }
}

/** What needs doing now. A counter at zero is not listed. */
function ToDoCard({
  data,
  channelId,
  failed,
}: {
  data: DashboardCounters | undefined
  /** The screen's channel, or undefined for all channels. */
  channelId: string | undefined
  /** The counts could not be loaded — say so rather than show a skeleton forever. */
  failed: boolean
}) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const counters = data?.counters
  const waiting = counters?.filter((counter) => counter.value > 0) ?? []

  let body: ReactNode
  if (counters === undefined) {
    body = failed ? (
      <p className="px-2 py-2 text-base text-muted-foreground">
        {t('admin.pages.home.operations.failed')}
      </p>
    ) : (
      TO_DO_SKELETON_ROWS.map((key) => (
        <div key={key} className="flex items-center gap-3 px-2 py-2">
          <Skeleton className="size-7 rounded-md" />
          <Skeleton className="h-4 w-48" />
        </div>
      ))
    )
  } else if (counters.length === 0) {
    body = (
      <p className="px-2 py-2 text-base text-muted-foreground">
        {t('admin.pages.home.operations.empty')}
      </p>
    )
  } else if (waiting.length === 0) {
    body = (
      <p className="flex items-center gap-2 px-2 py-2 text-base text-muted-foreground">
        <CircleCheckIcon className="size-4 text-success" />
        {t('admin.pages.home.operations.all_clear')}
      </p>
    )
  } else {
    body = waiting.map((counter) => (
      <CounterRow
        key={counter.key}
        counter={counter}
        link={counterLink(counter.link, channelId)}
        storeId={storeId}
      />
    ))
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.pages.home.operations.title')}</CardTitle>
        <CardDescription>{t('admin.pages.home.operations.subtitle')}</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-1 px-2 pt-0 pb-2">{body}</CardContent>
    </Card>
  )
}

function CounterRow({
  counter,
  link,
  storeId,
}: {
  counter: DashboardCounter
  link: CounterLink | undefined
  storeId: string
}) {
  const { t, i18n } = useTranslation()
  const { store } = useStore()
  const Icon = COUNTER_ICONS[counter.key] ?? CircleDotIcon
  const tone = COUNTER_TONES[counter.key]
  // The server sends a key, never copy, so the interface language always wins.
  // A counter an extension registers without translations reads as its own
  // humanized key and the count.
  const todoKey = `admin.pages.home.operations.counters.${counter.key}.todo`
  const count = counter.value
  const todo = i18n.exists(todoKey, { count })
    ? t(todoKey, { count })
    : `${t(`admin.pages.home.operations.counters.${counter.key}.label`, {
        defaultValue: humanizeKey(counter.key),
      })}: ${count.toLocaleString(i18n.language)}`
  // The low stock copy names the store's threshold, which the shell already
  // holds — so the count stays a number on the wire and the words stay a
  // translation.
  const threshold = store?.low_stock_threshold ?? 0
  const description = t(`admin.pages.home.operations.counters.${counter.key}.description`, {
    defaultValue: '',
    count: threshold,
  })
  // Only low stock has a hint; checking first keeps the others from logging a
  // missing key.
  const hintKey = `admin.pages.home.operations.counters.${counter.key}.hint`
  const hint = i18n.exists(hintKey, { count: threshold }) ? t(hintKey, { count: threshold }) : ''

  const row = (
    <Item
      render={
        link ? (
          <Link to={link.to} params={{ storeId }} search={{ filters: link.filters }} />
        ) : undefined
      }
      className={TO_DO_ROW_CLASS}
    >
      <ItemMedia variant="icon" className="size-7 rounded-md border">
        <Icon className={tone ? TONE_ICON_CLASS[tone] : 'text-muted-foreground'} />
      </ItemMedia>
      <ItemContent className="min-w-0 flex-row items-baseline gap-2">
        <ItemTitle>{todo}</ItemTitle>
        {hint && <span className="shrink-0 text-xs text-muted-foreground">{hint}</span>}
        {description && <span className="sr-only">{description}</span>}
      </ItemContent>
      {link && (
        <ItemActions>
          <ChevronRightIcon className="size-4 text-muted-foreground" />
        </ItemActions>
      )}
    </Item>
  )

  if (!description) return row

  return (
    <Tooltip>
      <TooltipTrigger render={row} />
      <TooltipContent side="right" className="max-w-xs">
        {description}
      </TooltipContent>
    </Tooltip>
  )
}

type RankingTab = 'customers' | 'categories' | 'companies' | 'sellers'

// Each tab is one contract query; the revenue metric doubles as the share bar.
/** One row's height. The rows, the five-row container and the loading
 *  skeleton all derive from it, so they cannot drift apart. */
const RANKING_ROW_HEIGHT = '5.25rem'

const RANKING_QUERIES: Record<
  RankingTab,
  {
    /** Single-dimension by construction: the card renders one name per row. */
    query: Omit<ReportingQuery, 'time_range' | 'filters' | 'dimensions'> & {
      dimensions: [string]
    }
    revenueMetric: string
    countMetric: string
    /** Where a row points. The route travels with the query that produced the
     *  row, so a new tab cannot forget one. */
    rowLink: (storeId: string, id: string) => LinkProps
    /** The seeded report this ranking is the top five of; the card links to it
     *  by name, since a report is addressed by id and names are translated. */
    reportKey: string
  }
> = {
  customers: {
    query: {
      metrics: ['total_sales', 'orders'],
      dimensions: ['customer'],
      sort: '-total_sales',
      limit: 5,
    },
    revenueMetric: 'total_sales',
    countMetric: 'orders',
    rowLink: (storeId, customerId) => ({
      to: '/$storeId/customers/$customerId',
      params: { storeId, customerId },
    }),
    reportKey: 'top_customers',
  },
  categories: {
    query: {
      metrics: ['net_sales', 'units_sold'],
      dimensions: ['category'],
      sort: '-net_sales',
      limit: 5,
    },
    revenueMetric: 'net_sales',
    countMetric: 'units_sold',
    rowLink: (storeId, categoryId) => ({
      to: '/$storeId/products/categories/$categoryId',
      params: { storeId, categoryId },
    }),
    reportKey: 'top_categories',
  },
  companies: {
    query: {
      metrics: ['total_sales', 'orders'],
      dimensions: ['company'],
      sort: '-total_sales',
      limit: 5,
    },
    revenueMetric: 'total_sales',
    countMetric: 'orders',
    rowLink: (storeId, companyId) => ({
      to: '/$storeId/companies/$companyId',
      params: { storeId, companyId },
    }),
    reportKey: 'top_companies',
  },
  // What each seller sold, on the line items that were theirs.
  sellers: {
    query: {
      metrics: ['net_sales', 'units_sold'],
      dimensions: ['seller'],
      sort: '-net_sales',
      limit: 5,
    },
    revenueMetric: 'net_sales',
    countMetric: 'units_sold',
    rowLink: (storeId, sellerId) => ({
      to: '/$storeId/sellers/$sellerId',
      params: { storeId, sellerId },
    }),
    reportKey: 'seller_payouts',
  },
}

function RankingsCard({
  scope,
  tabs,
}: {
  scope: Pick<ReportingQuery, 'time_range' | 'filters'>
  /** Permission-filtered, non-empty — the parent hides the card otherwise. */
  tabs: RankingTab[]
}) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const [tab, setTab] = useState<RankingTab>(tabs[0])

  const { query, revenueMetric, countMetric, rowLink, reportKey } = RANKING_QUERIES[tab]
  // The seeded report's own name, from the same keys the seeder writes it with.
  const reportName = t(`admin.pages.home.rankings.report_names.${reportKey}`)
  const { report } = useSavedReportByName(reportName)
  // Read from the query rather than stored beside it: two copies can disagree,
  // and a row asked for a dimension it was not grouped by renders unnamed.
  const [dimensionName] = query.dimensions
  const { data, error, isPlaceholderData } = useReportingQuery({ ...query, ...scope })

  // Placeholder data belongs to the previous tab (other dimension, other
  // metrics) — show the skeleton until this tab's own rows arrive.
  const rows = (isPlaceholderData ? undefined : data)?.rows.map((row) => {
    const dimension = entityDimension(row, dimensionName)
    const amount = row.metrics[revenueMetric]
    const count = row.metrics[countMetric]?.value ?? 0
    return {
      key: dimension.id ?? dimension.label,
      dimension,
      amount: metricNumberForChart(amount?.value),
      display: amount?.display ?? String(amount?.value ?? 0),
      // Named after the metric being counted, not the tab: companies count
      // orders and sellers count units, so a tab-based ternary mislabels one
      // of them the moment a tab is added.
      meta:
        countMetric === 'orders'
          ? t('admin.pages.home.rankings.orders_count', { count })
          : t('admin.pages.home.rankings.units_count', { count }),
    }
  })

  const maxAmount = rows?.length ? Math.max(...rows.map((row) => row.amount)) : 0

  return (
    <Card>
      {/* Stacked on a phone, side by side once there is width for both. Put
          beside a four-tab strip on a narrow screen the heading gets a column
          of its own barely wider than one word, and every line wraps. */}
      <CardHeader className="flex flex-col items-stretch gap-3 sm:flex-row sm:items-start sm:justify-between sm:gap-4">
        <div className="flex flex-col gap-2">
          <CardTitle>{t('admin.pages.home.rankings.title')}</CardTitle>
          <CardDescription>{t('admin.pages.home.rankings.subtitle')}</CardDescription>
        </div>
        {/* The strip scrolls sideways rather than wrapping: a wrapped tab list
            reads as two rows of unrelated buttons, and the labels are names
            that must not be broken mid-word. */}
        <Tabs
          value={tab}
          onValueChange={(value) => setTab(value as RankingTab)}
          className="min-w-0 max-w-full overflow-x-auto [scrollbar-width:none] [&::-webkit-scrollbar]:hidden"
        >
          <TabsList className="w-max">
            {tabs.map((value) => (
              <TabsTrigger key={value} value={value} className="whitespace-nowrap">
                {t(`admin.pages.home.rankings.tabs.${value}`)}
              </TabsTrigger>
            ))}
          </TabsList>
        </Tabs>
      </CardHeader>
      {/* Five rows tall whatever the tab holds — rows, a skeleton, an empty
          note or an error all live at this height, so the page below never
          moves as tabs are switched or data arrives. */}
      <CardContent
        className="h-[calc(var(--ranking-row)*5)] p-0"
        style={{ '--ranking-row': RANKING_ROW_HEIGHT } as CSSProperties}
      >
        {rows === undefined ? (
          error ? (
            <p className="px-4 pt-4 text-base text-muted-foreground">{t('admin.errors.generic')}</p>
          ) : (
            <RankingRowsSkeleton />
          )
        ) : rows.length === 0 ? (
          <p className="px-4 pt-4 text-base text-muted-foreground">
            {t('admin.pages.home.rankings.empty')}
          </p>
        ) : (
          // Five rows tall, whatever the tab returns: the card keeps one height
          // so the page below it does not jump as tabs are switched, and a
          // longer ranking scrolls rather than stretching the layout.
          <ScrollArea className="h-full">
            <div className="flex flex-col">
              {rows.map((row, index) => {
                const body = (
                  <>
                    <div className="flex items-baseline justify-between gap-3">
                      <span className="flex min-w-0 items-baseline gap-2 text-base">
                        <span className="w-5 shrink-0 text-muted-foreground tabular-nums">
                          {index + 1}.
                        </span>
                        <DimensionLabel dimension={row.dimension} />
                      </span>
                      <span className="shrink-0 text-right">
                        <span className="block text-base font-medium tabular-nums">
                          {row.display}
                        </span>
                        <span className="block text-xs text-muted-foreground">{row.meta}</span>
                      </span>
                    </div>
                    <Progress className="mt-2 pl-7" value={sharePercent(row.amount, maxAmount)} />
                  </>
                )
                // With the position: one customer can fill two rows when some of
                // their orders store email encrypted and some in plain text.
                const rowKey = `${tab}-${index}-${row.key}`
                // A fixed row height: only customer rows carry a sub-line, so
                // without it the list is a different height on every tab and
                // the card resizes as they are switched.
                const rowClass =
                  'flex h-(--ranking-row) flex-col justify-center border-border-subtle border-b px-4 text-foreground no-underline last:border-0'

                // The whole row is the target rather than just the name: a
                // ranking row is one thing, and a link the width of a name is a
                // small target beside the figures it belongs to. A row whose key
                // has no record behind it ("Unassigned") stays inert.
                return row.dimension.id ? (
                  <Link
                    key={rowKey}
                    {...rowLink(storeId, row.dimension.id)}
                    className={cn(rowClass, 'transition-colors hover:bg-accent/60')}
                  >
                    {body}
                  </Link>
                ) : (
                  <div key={rowKey} className={rowClass}>
                    {body}
                  </div>
                )
              })}
            </div>
          </ScrollArea>
        )}
      </CardContent>
      {/* Five rows is the top of a longer report; the footer is the way to the
          rest of it, below the rows rather than competing with the tabs. */}
      <Can I="read" a={Subject.SavedReport}>
        <CardFooter className="justify-end">
          <Button asChild variant="ghost" size="sm" disabled={!report}>
            {report ? (
              <Link to="/$storeId/reports/$reportId" params={{ storeId, reportId: report.id }}>
                {t('admin.pages.home.rankings.view_report')}
                <ChevronRightIcon className="size-4" />
              </Link>
            ) : (
              // The report is looked up by name, so until it resolves — or if
              // a merchant deleted that built-in — the list is the honest
              // destination rather than a link to nothing.
              <Link to="/$storeId/reports" params={{ storeId }} search={{ search: reportName }}>
                {t('admin.pages.home.rankings.view_report')}
                <ChevronRightIcon className="size-4" />
              </Link>
            )}
          </Button>
        </CardFooter>
      </Can>
    </Card>
  )
}

function RankingRowsSkeleton() {
  return (
    <div className="flex flex-col">
      {['rank-1', 'rank-2', 'rank-3', 'rank-4', 'rank-5'].map((key) => (
        <div
          key={key}
          className="flex h-(--ranking-row) flex-col justify-center border-border-subtle border-b px-4 last:border-0"
        >
          <div className="flex items-center justify-between gap-3">
            <Skeleton className="h-4 w-40" />
            <Skeleton className="h-4 w-16" />
          </div>
          <Skeleton className="mt-2 h-1 w-full rounded-full" />
        </div>
      ))}
    </div>
  )
}

function TopProducts({ scope }: { scope: Pick<ReportingQuery, 'time_range' | 'filters'> }) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()

  const { data: result, isPlaceholderData } = useReportingQuery({
    metrics: ['net_sales', 'units_sold'],
    dimensions: ['product'],
    compare: 'previous_period',
    sort: '-net_sales',
    limit: 5,
    ...scope,
  })
  // Rows from the previous scope would sit under the new channel's heading.
  const data = isPlaceholderData ? undefined : result

  if (!data || data.rows.length === 0) {
    return null
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.pages.home.top_products')}</CardTitle>
        <CardDescription>{t('admin.pages.home.top_products_description')}</CardDescription>
      </CardHeader>
      <CardContent className="p-0">
        <Table roundedBottom>
          <TableHeader>
            <TableHeaderRow>
              <TableHead>{t('admin.pages.home.columns.product')}</TableHead>
              <TableHead className="text-right">{t('admin.pages.home.columns.price')}</TableHead>
              <TableHead className="text-right">{t('admin.pages.home.columns.sold')}</TableHead>
              <TableHead className="text-right">{t('admin.fields.total.label')}</TableHead>
              <TableHead className="text-right">{t('admin.pages.home.columns.trend')}</TableHead>
            </TableHeaderRow>
          </TableHeader>
          <TableBody>
            {data.rows.map((row) => {
              const product = entityDimension(row, 'product')
              const productId = product.id
              const revenue = row.metrics.net_sales
              const thumbnail = metaString(product, 'thumbnail_url') ?? null
              const price = metaString(product, 'price')

              return (
                <TableRow key={productId ?? product.label}>
                  <TableCell>
                    <ProductIdentity
                      name={product.label}
                      thumbnailUrl={thumbnail}
                      size="sm"
                      render={
                        productId ? (
                          <Link
                            to="/$storeId/products/$productId"
                            params={{ storeId, productId }}
                          />
                        ) : undefined
                      }
                    />
                  </TableCell>
                  <TableCell className="text-right text-muted-foreground">{price ?? '-'}</TableCell>
                  <TableCell className="text-right">{row.metrics.units_sold?.value ?? 0}</TableCell>
                  <TableCell className="text-right font-medium">
                    {revenue?.display ?? revenue?.value}
                  </TableCell>
                  <TableCell className="text-right">
                    <GrowthBadge growth={revenue?.growth} />
                  </TableCell>
                </TableRow>
              )
            })}
          </TableBody>
        </Table>
      </CardContent>
    </Card>
  )
}

function DashboardWidgetsSkeleton() {
  return (
    <>
      <ReportSkeleton />
      <Card>
        <CardHeader>
          <Skeleton className="h-5 w-32" />
          <Skeleton className="h-4 w-56" />
        </CardHeader>
        <CardContent className="p-0">
          <RankingRowsSkeleton />
        </CardContent>
      </Card>
    </>
  )
}
