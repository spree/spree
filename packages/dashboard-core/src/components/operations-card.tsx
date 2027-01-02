import type { DashboardCounter } from '@spree/admin-sdk'
import {
  Badge,
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
  cn,
  IconTile,
  Item,
  ItemActions,
  ItemContent,
  ItemMedia,
  ItemTitle,
  Skeleton,
  type Tint,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from '@spree/dashboard-ui'
import {
  ArrowLeftRightIcon,
  ChevronRightIcon,
  CircleCheckIcon,
  CircleDotIcon,
  CreditCardIcon,
  PackageXIcon,
  ReceiptTextIcon,
  RotateCcwIcon,
  ShieldAlertIcon,
  TriangleAlertIcon,
  TruckIcon,
} from '@spree/dashboard-ui/icons'
import { Link, type LinkProps } from '@tanstack/react-router'
import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'

/** One line per counter, inset so the hover reads as a rounded row like the
 *  list tables. */
const OPERATIONS_ROW_CLASS = 'flex-nowrap gap-3 rounded-xl px-2 py-2'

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
  orders_missing_invoice: ReceiptTextIcon,
  low_stock_items: TriangleAlertIcon,
  out_of_stock_items: PackageXIcon,
}

/** Stock that has run out costs sales now; running low is a warning. Every
 *  other counter is a queue to work through and stays neutral. */
const COUNTER_TONES: Record<string, 'destructive' | 'warning'> = {
  out_of_stock_items: 'destructive',
  low_stock_items: 'warning',
}

type CounterGroup = 'orders' | 'post_sale' | 'inventory' | 'other'

const GROUP_TINTS: Record<CounterGroup, Tint> = {
  orders: 'blue',
  post_sale: 'violet',
  inventory: 'orange',
  other: 'teal',
}

/** A counter's heading follows the list it opens, so an extension's counter
 *  lands under the right one without the dashboard knowing its key. */
const RESOURCE_GROUPS: Record<string, CounterGroup> = {
  orders: 'orders',
  returns: 'post_sale',
  exchanges: 'post_sale',
  claims: 'post_sale',
  products: 'inventory',
  inventory: 'inventory',
}

const GROUP_ORDER: CounterGroup[] = ['orders', 'post_sale', 'inventory', 'other']

function groupCounters(counters: DashboardCounter[]) {
  return GROUP_ORDER.map((group) => ({
    group,
    counters: counters.filter(
      (counter) => (RESOURCE_GROUPS[counter.link?.resource ?? ''] ?? 'other') === group,
    ),
  })).filter(({ counters }) => counters.length > 0)
}

/** The filters a counter's link carries, as a resource list reads them from its address. */
export function counterFilters(link: NonNullable<DashboardCounter['link']>) {
  return link.filters.map((filter) => ({ id: `home-${filter.field}`, ...filter }))
}

/**
 * What needs attention right now: one row per counter, grouped by the list it
 * opens. The server decides which counters there are; the panel showing them
 * decides where each one leads.
 */
export function OperationsCard({
  counters,
  linkFor,
  failed,
  className,
  lowStockThreshold = 0,
  skeletonRows = 5,
}: {
  /** Undefined while they load. */
  counters: DashboardCounter[] | undefined
  /** The list a counter opens, or undefined when this panel has none for it. */
  linkFor: (counter: DashboardCounter) => LinkProps | undefined
  /** The counts could not be loaded — say so rather than show a skeleton forever. */
  failed: boolean
  className?: string
  /** The store's threshold, which the low stock counter's wording names. */
  lowStockThreshold?: number
  /** How many counters to expect, so the card holds its height until they arrive. */
  skeletonRows?: number
}) {
  const { t } = useTranslation()

  let body: ReactNode
  if (counters === undefined) {
    body = failed ? (
      <p className="px-2 py-1.5 text-base text-muted-foreground">
        {t('admin.pages.home.operations.failed')}
      </p>
    ) : (
      Array.from({ length: skeletonRows }, (_, index) => (
        // biome-ignore lint/suspicious/noArrayIndexKey: placeholders have no identity
        <div key={index} className="flex items-center gap-3 px-2 py-2">
          <Skeleton className="size-8 rounded-lg" />
          <Skeleton className="h-4 flex-1" />
          <Skeleton className="h-4 w-8" />
        </div>
      ))
    )
  } else if (counters.length === 0) {
    body = (
      <p className="px-2 py-1.5 text-base text-muted-foreground">
        {t('admin.pages.home.operations.empty')}
      </p>
    )
  } else if (counters.every((counter) => counter.value === 0)) {
    body = (
      <p className="flex items-center gap-2 px-2 py-1.5 text-base text-muted-foreground">
        <CircleCheckIcon className="size-4 text-success" />
        {t('admin.pages.home.operations.all_clear')}
      </p>
    )
  } else {
    body = groupCounters(counters).map(({ group, counters }) => (
      <div key={group}>
        <h3 className="px-2 pt-2 pb-1 text-xs font-medium text-muted-foreground">
          {t(`admin.pages.home.operations.groups.${group}`)}
        </h3>
        {counters.map((counter) => (
          <CounterRow
            key={counter.key}
            counter={counter}
            tint={GROUP_TINTS[group]}
            link={linkFor(counter)}
            lowStockThreshold={lowStockThreshold}
          />
        ))}
      </div>
    ))
  }

  return (
    <Card className={className}>
      <CardHeader>
        <CardTitle>{t('admin.pages.home.operations.title')}</CardTitle>
        <CardDescription>{t('admin.pages.home.operations.subtitle')}</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-1 px-3 pt-1 pb-3">{body}</CardContent>
    </Card>
  )
}

function CounterRow({
  counter,
  tint,
  link,
  lowStockThreshold,
}: {
  counter: DashboardCounter
  tint: Tint
  link: LinkProps | undefined
  lowStockThreshold: number
}) {
  const { t, i18n } = useTranslation()
  const Icon = COUNTER_ICONS[counter.key] ?? CircleDotIcon
  const idle = counter.value === 0
  const tone = idle ? undefined : COUNTER_TONES[counter.key]
  // The server sends a key, never copy, so the interface language always wins.
  // A counter an extension registers without translations reads as its own
  // humanized key rather than a raw slug.
  const label = t(`admin.pages.home.operations.counters.${counter.key}.label`, {
    defaultValue: humanizeKey(counter.key),
  })
  const description = t(`admin.pages.home.operations.counters.${counter.key}.description`, {
    defaultValue: '',
    count: lowStockThreshold,
  })
  // Only low stock has a hint; checking first keeps the others from logging a
  // missing key.
  const hintKey = `admin.pages.home.operations.counters.${counter.key}.hint`
  const hint = i18n.exists(hintKey, { count: lowStockThreshold })
    ? t(hintKey, { count: lowStockThreshold })
    : ''
  // An empty list is a dead end, so a counter at zero is not a link.
  const target = idle ? undefined : link

  const row = (
    <Item render={target ? <Link {...target} /> : undefined} className={OPERATIONS_ROW_CLASS}>
      <ItemMedia>
        <IconTile tint={tint} className={cn(idle && 'opacity-50 grayscale')}>
          <Icon />
        </IconTile>
      </ItemMedia>
      <ItemContent className="min-w-0 flex-row items-baseline gap-2">
        <ItemTitle className={cn(idle && 'font-normal text-muted-foreground')}>{label}</ItemTitle>
        {hint && <span className="shrink-0 text-xs text-muted-foreground">{hint}</span>}
        {description && <span className="sr-only">{description}</span>}
      </ItemContent>
      <ItemActions className="gap-2">
        {idle ? (
          <span className="text-base tabular-nums text-muted-foreground">0</span>
        ) : (
          <Badge variant={tone ?? 'secondary'} className="tabular-nums">
            {counter.value.toLocaleString()}
          </Badge>
        )}
        {/* Holds the chevron's place on rows without one, so the counts line up. */}
        {target ? (
          <ChevronRightIcon className="size-4 text-muted-foreground" />
        ) : (
          <span aria-hidden className="size-4" />
        )}
      </ItemActions>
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
