import type { ReportingGrain, ReportingSchema, ReportingSchemaDimension } from '@spree/admin-sdk'
import {
  CountryMultiCombobox,
  MarketMultiCombobox,
  ResourceMultiAutocomplete,
  resolveDatePreset,
  useStore,
} from '@spree/dashboard-core'
import {
  Button,
  Checkbox,
  cn,
  type DateRange,
  DateRangePicker,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
  Field,
  FieldLabel,
  fieldTriggerClassName,
  Input,
  Popover,
  PopoverContent,
  PopoverTrigger,
  SearchInput,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Switch,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from '@spree/dashboard-ui'
import { ArrowUpDownIcon, ChevronsUpDownIcon, PlusIcon, XIcon } from '@spree/dashboard-ui/icons'
import { format, parse } from 'date-fns'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { categoryAutocompleteProps } from '../../../hooks/use-categories'
import { channelAutocompleteProps, useChannels } from '../../../hooks/use-channels'
import { customerAutocompleteProps } from '../../../hooks/use-customers'
import { useAllMarkets } from '../../../hooks/use-markets'
import { productAutocompleteProps } from '../../../hooks/use-products'
import {
  maxBuckets as bucketCeiling,
  draftWithMetric,
  familyOfMetrics,
  findDimension,
  hourGrainFitsRange,
  isTimeDimension,
  type ReportDraft,
  type ReportFilter,
  servableGrain,
} from './report-draft'

const NONE = '__none__'
const CUSTOM_RANGE = '__custom__'

interface ReportBuilderProps {
  draft: ReportDraft
  onChange: (draft: ReportDraft) => void
  schema: ReportingSchema
}

/**
 * The row of controls above a report, driven entirely by the reporting schema:
 * which metrics exist, which dimensions they can be grouped or filtered by,
 * which time presets the server knows. Nothing in here names a metric.
 */
export function ReportBuilder({ draft, onChange, schema }: ReportBuilderProps) {
  const { t } = useTranslation()
  const { timezone } = useStore()
  const dimension = findDimension(schema, draft.dimension)
  const timeDimension = isTimeDimension(dimension)

  // A filter added from the menu opens straight away, ready for its values.
  const [addedFilter, setAddedFilter] = useState<string | null>(null)

  const update = (patch: Partial<ReportDraft>) => onChange({ ...draft, ...patch })

  const groupableDimensions = schema.dimensions.filter((d) =>
    draft.metrics.every((metric) => d.compatible_metrics.includes(metric)),
  )
  const dimensionOptions = [
    { value: NONE, label: t('admin.reports.builder.none') },
    ...groupableDimensions.map((d) => ({ value: d.name, label: d.label })),
  ]

  const maxBuckets = bucketCeiling(schema)
  const hourGrainFits = hourGrainFitsRange(draft.timeRange, maxBuckets)

  const grainOptions = (dimension?.grains ?? [])
    .filter((grain) => grain !== 'hour' || hourGrainFits)
    .map((grain) => ({
      value: grain,
      label: t(`admin.reports.grains.${grain}`),
    }))

  // Presets come from the schema (named + common relative ranges); whatever a
  // saved report carries stays selectable even if it is not among them.
  const presetValue = 'preset' in draft.timeRange ? draft.timeRange.preset : CUSTOM_RANGE
  const presetOptions = [
    ...schema.time_range.presets.map((preset) => ({ value: preset.name, label: preset.label })),
    { value: CUSTOM_RANGE, label: t('admin.reports.builder.custom_range') },
  ]
  if (!presetOptions.some((option) => option.value === presetValue)) {
    presetOptions.unshift({ value: presetValue, label: presetValue.replace(/_/g, ' ') })
  }
  // A custom range travels as bare dates: the server widens them to the
  // store's whole day on each edge, so the last day is never cut off at
  // the browser's midnight and no browser timezone leaks into the query.
  const defaultRange = resolveDatePreset('last_30_days', timezone)
  const customRange: DateRange =
    'since' in draft.timeRange
      ? {
          from: parse(draft.timeRange.since, 'yyyy-MM-dd', new Date()),
          to: parse(draft.timeRange.until, 'yyyy-MM-dd', new Date()),
        }
      : {
          from: parse(defaultRange.from as string, 'yyyy-MM-dd', new Date()),
          to: parse(defaultRange.to as string, 'yyyy-MM-dd', new Date()),
        }
  const dateRangeValue = (range: DateRange) => ({
    since: format(range.from, 'yyyy-MM-dd'),
    until: format(range.to, 'yyyy-MM-dd'),
  })

  // Same compatibility rule as Group by: an order-level metric cannot be
  // filtered by a line-item dimension, and the compiler would refuse it.
  const filterableDimensions = schema.dimensions.filter(
    (d) =>
      d.type !== 'time' &&
      draft.metrics.every((metric) => d.compatible_metrics.includes(metric)) &&
      !draft.filters.some((filter) => filter.dimension === d.name),
  )

  const metricOptions = draft.metrics.map((name) => ({
    value: name,
    label: schema.metrics.find((metric) => metric.name === name)?.label ?? name,
  }))
  const directionOptions = [
    { value: 'desc', label: t('admin.reports.builder.sort_desc') },
    { value: 'asc', label: t('admin.reports.builder.sort_asc') },
  ]

  function setDimension(value: string) {
    const next = value === NONE ? null : value
    const definition = findDimension(schema, next)
    update({
      dimension: next,
      // Falls back to day, not grains[0]: hour leads the list, and silently
      // switching a merchant to an hourly series is never what they meant.
      // The range matters too — a dimension that offers hour cannot keep it
      // over a range the server would refuse.
      grain: servableGrain(draft, definition, maxBuckets),
    })
  }

  // Widening the range can put the hour grain out of reach. The draft keeps
  // whatever it had, so the grain is stepped down here rather than left to
  // send a query the picker no longer offers an option for.
  function setTimeRange(timeRange: ReportDraft['timeRange']) {
    const patch: Partial<ReportDraft> = { timeRange }
    if (draft.grain === 'hour' && !hourGrainFitsRange(timeRange, maxBuckets)) {
      patch.grain = 'day'
    }
    update(patch)
  }

  function setPreset(value: string) {
    setTimeRange(value === CUSTOM_RANGE ? dateRangeValue(customRange) : { preset: value })
  }

  function addFilter(name: string) {
    setAddedFilter(name)
    update({ filters: [...draft.filters, { dimension: name, values: [] }] })
  }

  function setFilter(index: number, filter: ReportFilter) {
    update({ filters: draft.filters.map((current, i) => (i === index ? filter : current)) })
  }

  function removeFilter(index: number) {
    update({ filters: draft.filters.filter((_, i) => i !== index) })
  }

  const sortMetric =
    draft.sortMetric && draft.metrics.includes(draft.sortMetric)
      ? draft.sortMetric
      : (draft.metrics[0] ?? null)

  return (
    <section
      aria-label={t('admin.reports.builder.title')}
      className="flex flex-wrap items-start gap-x-4 gap-y-3"
    >
      <div className="flex min-w-0 flex-1 flex-wrap items-center gap-2 max-sm:basis-full">
        <OptionSelect
          items={presetOptions}
          value={presetValue}
          onValueChange={setPreset}
          label={t('admin.reports.builder.time_range')}
          inline
        />
        {presetValue === CUSTOM_RANGE && (
          <DateRangePicker
            value={customRange}
            onChange={(range) => setTimeRange(dateRangeValue(range))}
            timezone={timezone}
          />
        )}

        <MetricsPicker draft={draft} onChange={onChange} schema={schema} />

        <OptionSelect
          items={dimensionOptions}
          value={draft.dimension ?? NONE}
          onValueChange={setDimension}
          label={t('admin.reports.builder.group_by')}
          inline
        />

        {timeDimension && grainOptions.length > 0 && (
          <OptionSelect
            items={grainOptions}
            value={draft.grain}
            onValueChange={(value) => update({ grain: value as ReportingGrain })}
            label={t('admin.reports.builder.grain')}
            inline
          />
        )}

        {draft.filters.map((filter, index) => (
          <FilterChip
            key={filter.dimension}
            filter={filter}
            dimension={findDimension(schema, filter.dimension)}
            defaultOpen={filter.dimension === addedFilter}
            onChange={(values) => setFilter(index, { ...filter, values })}
            onRemove={() => removeFilter(index)}
          />
        ))}

        {filterableDimensions.length > 0 && (
          <DropdownMenu>
            <DropdownMenuTrigger
              render={
                <Button variant="outline" size="sm">
                  <PlusIcon className="size-4" />
                  {t('admin.reports.builder.add_filter')}
                </Button>
              }
            />
            <DropdownMenuContent align="start">
              {filterableDimensions.map((d) => (
                <DropdownMenuItem key={d.name} onClick={() => addFilter(d.name)}>
                  {d.label}
                </DropdownMenuItem>
              ))}
            </DropdownMenuContent>
          </DropdownMenu>
        )}
      </div>

      <div className="flex items-center gap-4">
        <Field orientation="horizontal" className="min-h-8 w-auto">
          <Switch
            id="report-compare"
            checked={draft.compare}
            onCheckedChange={(checked) => update({ compare: checked })}
          />
          <FieldLabel htmlFor="report-compare" className="font-normal">
            {t('admin.reports.builder.compare')}
          </FieldLabel>
        </Field>
        {draft.dimension && !timeDimension && (
          <Popover>
            <Tooltip>
              <TooltipTrigger asChild>
                <PopoverTrigger asChild>
                  <Button variant="outline" size="sm" aria-label={t('admin.reports.builder.sort')}>
                    <ArrowUpDownIcon className="size-4" />
                  </Button>
                </PopoverTrigger>
              </TooltipTrigger>
              <TooltipContent>{t('admin.reports.builder.sort')}</TooltipContent>
            </Tooltip>
            <PopoverContent align="end" className="flex w-72 flex-col gap-4 p-4">
              <Field>
                <FieldLabel>{t('admin.reports.builder.sort')}</FieldLabel>
                <OptionSelect
                  items={metricOptions}
                  value={sortMetric}
                  onValueChange={(value) => update({ sortMetric: value })}
                  label={t('admin.reports.builder.sort')}
                  disabled={metricOptions.length === 0}
                />
              </Field>
              <Field>
                <FieldLabel>{t('admin.reports.builder.direction')}</FieldLabel>
                <OptionSelect
                  items={directionOptions}
                  value={draft.sortDirection}
                  onValueChange={(value) => update({ sortDirection: value as 'asc' | 'desc' })}
                  label={t('admin.reports.builder.direction')}
                />
              </Field>
              <Field>
                <FieldLabel htmlFor="report-limit">{t('admin.reports.builder.limit')}</FieldLabel>
                <Input
                  id="report-limit"
                  type="number"
                  min={1}
                  max={schema.limits.max}
                  value={draft.limit}
                  onChange={(event) => {
                    const next = Number.parseInt(event.target.value, 10)
                    if (Number.isFinite(next))
                      update({ limit: Math.min(Math.max(next, 1), schema.limits.max) })
                  }}
                />
              </Field>
            </PopoverContent>
          </Popover>
        )}
      </div>
    </section>
  )
}

/** A compact field that names its setting and shows the current choice. */
function ToolbarTrigger({
  label,
  children,
  className,
  ...props
}: React.ComponentProps<'button'> & { label: string }) {
  return (
    <button
      type="button"
      data-size="sm"
      className={cn(fieldTriggerClassName, 'w-auto max-w-full', className)}
      {...props}
    >
      <span className="text-muted-foreground">{label}</span>
      <span className="flex min-w-0 items-center gap-1 truncate">{children}</span>
      <ChevronsUpDownIcon className="size-3.5 text-muted-foreground" />
    </button>
  )
}

/**
 * Metrics from different families cannot be combined in one query, so they are
 * listed by family. Picking one from another family switches the report to it.
 */
function MetricsPicker({ draft, onChange, schema }: ReportBuilderProps) {
  const { t } = useTranslation()
  const [search, setSearch] = useState('')
  const [leadingFamily, setLeadingFamily] = useState<string | null>(null)
  const dimensions = [draft.dimension, ...draft.filters.map((filter) => filter.dimension)].map(
    (name) => findDimension(schema, name),
  )
  const activeFamily = familyOfMetrics(schema, draft.metrics)?.name ?? null
  const grouped = schema.families?.length > 1

  const term = search.trim().toLowerCase()
  const matching = schema.metrics.filter((metric) => metric.label.toLowerCase().includes(term))
  const groups = (
    schema.families?.length > 0
      ? schema.families.map((family) => ({
          name: family.name,
          label: family.label,
          metrics: matching.filter((metric) => family.metrics.includes(metric.name)),
        }))
      : [{ name: 'all', label: '', metrics: matching }]
  )
    .filter((group) => group.metrics.length > 0)
    .sort((a, b) => Number(b.name === leadingFamily) - Number(a.name === leadingFamily))

  const [first, ...others] = draft.metrics.map(
    (name) => schema.metrics.find((metric) => metric.name === name)?.label ?? name,
  )

  return (
    <Popover
      onOpenChange={(open) => {
        if (!open) return
        setSearch('')
        // The report's own family comes first. Settled on opening, so the list
        // does not reorder under the pointer when a pick switches families.
        setLeadingFamily(activeFamily)
      }}
    >
      <PopoverTrigger asChild>
        <ToolbarTrigger
          label={t('admin.reports.builder.metrics')}
          aria-invalid={draft.metrics.length === 0 || undefined}
        >
          {first}
          {others.length > 0 && <span className="text-muted-foreground">+{others.length}</span>}
        </ToolbarTrigger>
      </PopoverTrigger>
      <PopoverContent align="start" className="w-80 max-w-[calc(100vw-1rem)] p-0">
        <div className="border-b border-border p-2">
          <SearchInput
            value={search}
            onValueChange={setSearch}
            placeholder={t('admin.common.search_placeholder')}
            aria-label={t('admin.common.search_placeholder')}
            clearLabel={t('admin.actions.clear')}
          />
        </div>
        <div className="flex max-h-80 flex-col gap-3 overflow-y-auto p-2">
          {groups.map((group) => {
            const otherFamily = activeFamily !== null && group.name !== activeFamily
            return (
              <div key={group.name} className="flex flex-col">
                {grouped && (
                  <span className="px-2 py-1 text-xs font-medium text-muted-foreground">
                    {group.label}
                  </span>
                )}
                {group.metrics.map((metric) => {
                  const id = `metric-${metric.name}`
                  // Greyed out only when the breakdown or a filter this report
                  // already carries cannot break this metric down.
                  const incompatible =
                    !otherFamily &&
                    dimensions.some((d) => d && !d.compatible_metrics.includes(metric.name))
                  return (
                    <Field
                      key={metric.name}
                      orientation="horizontal"
                      className="rounded-lg px-2 hover:bg-accent"
                    >
                      <Checkbox
                        id={id}
                        checked={draft.metrics.includes(metric.name)}
                        disabled={incompatible}
                        onCheckedChange={(checked) =>
                          onChange(draftWithMetric(draft, schema, metric.name, checked))
                        }
                      />
                      <FieldLabel
                        htmlFor={id}
                        title={
                          otherFamily
                            ? t('admin.reports.builder.switches_family', { family: group.label })
                            : (metric.description ?? undefined)
                        }
                        className={cn(
                          'flex-1 py-1.5 font-normal',
                          incompatible && 'text-muted-foreground',
                        )}
                      >
                        {metric.label}
                      </FieldLabel>
                    </Field>
                  )
                })}
              </div>
            )
          })}
          {groups.length === 0 && (
            <p className="p-2 text-base text-muted-foreground">{t('admin.common.no_results')}</p>
          )}
        </div>
        {grouped && (
          <p className="border-t border-border px-4 py-3 text-xs text-muted-foreground">
            {t('admin.reports.builder.one_family_only')}
          </p>
        )}
      </PopoverContent>
    </Popover>
  )
}

/** One filter: a capsule showing what it narrows to, which opens its values. */
function FilterChip({
  filter,
  dimension,
  defaultOpen,
  onChange,
  onRemove,
}: {
  filter: ReportFilter
  dimension: ReportingSchemaDimension | undefined
  defaultOpen: boolean
  onChange: (values: string[]) => void
  onRemove: () => void
}) {
  const { t } = useTranslation()
  const label = dimension?.label ?? filter.dimension
  // Only a fixed list of values has names here; records show how many are picked.
  const summary = dimension?.values?.length
    ? dimension.values
        .filter((value) => filter.values.includes(value.name))
        .map((value) => value.label)
        .join(', ')
    : filter.values.length || ''

  return (
    <span className="inline-flex h-8 max-w-full items-center rounded-full bg-secondary pe-1.5 text-base has-focus-visible:shadow-field-focus">
      <Popover defaultOpen={defaultOpen}>
        <PopoverTrigger asChild>
          <button
            type="button"
            className="flex h-full min-w-0 cursor-pointer items-center gap-1.5 rounded-s-full ps-3 pe-1.5 outline-none hover:bg-accent-strong focus-visible:bg-accent-strong"
          >
            <span className="text-muted-foreground">{label}</span>
            {summary && <span className="truncate font-medium tabular-nums">{summary}</span>}
          </button>
        </PopoverTrigger>
        <PopoverContent align="start" className="flex w-80 flex-col gap-3 p-4">
          <span className="text-base font-medium">{label}</span>
          <FilterValues dimension={dimension} values={filter.values} onChange={onChange} />
        </PopoverContent>
      </Popover>
      <button
        type="button"
        aria-label={`${t('admin.reports.builder.remove_filter')}: ${label}`}
        onClick={onRemove}
        className="inline-flex size-5 shrink-0 cursor-pointer items-center justify-center rounded-full text-muted-foreground outline-none hover:bg-accent-strong hover:text-foreground focus-visible:bg-accent-strong"
      >
        <XIcon className="size-3" />
      </button>
    </span>
  )
}

/** Value picker for one filter, chosen by how the dimension is keyed. */
function FilterValues({
  dimension,
  values,
  onChange,
}: {
  dimension: ReportingSchemaDimension | undefined
  values: string[]
  onChange: (values: string[]) => void
}) {
  const { t } = useTranslation()

  if (!dimension) return null

  if (dimension.values?.length) {
    return (
      <CheckboxList
        idPrefix={`filter-${dimension.name}`}
        options={dimension.values.map((value) => ({ value: value.name, label: value.label }))}
        values={values}
        onChange={onChange}
      />
    )
  }

  // Lookup-backed filters pick records through the same autocompletes the
  // rest of the dashboard uses; a lookup without a picker falls back to ids.
  const key = `report-filter-${dimension.name}`
  switch (dimension.lookup) {
    case 'channel':
      return <ChannelFilterValues values={values} onChange={onChange} />
    case 'category':
      return (
        <ResourceMultiAutocomplete
          {...categoryAutocompleteProps(key)}
          value={values}
          onChange={onChange}
        />
      )
    case 'product':
      return (
        <ResourceMultiAutocomplete
          {...productAutocompleteProps(key)}
          value={values}
          onChange={onChange}
        />
      )
    case 'customer':
      return (
        <ResourceMultiAutocomplete
          {...customerAutocompleteProps(key)}
          value={values}
          onChange={onChange}
        />
      )
    case 'market':
      return <MarketFilterValues values={values} onChange={onChange} />
    case 'country':
      return <CountryMultiCombobox value={values} onValueChange={onChange} />
    default:
      return (
        <Input
          value={values.join(', ')}
          placeholder={t('admin.reports.builder.ids_placeholder')}
          onChange={(event) =>
            onChange(
              event.target.value
                .split(',')
                .map((v) => v.trim())
                .filter(Boolean),
            )
          }
        />
      )
  }
}

function CheckboxList({
  idPrefix,
  options,
  values,
  onChange,
}: {
  idPrefix: string
  options: Array<{ value: string; label: string }>
  values: string[]
  onChange: (values: string[]) => void
}) {
  return (
    <div className="flex flex-col gap-1.5">
      {options.map((option) => {
        const id = `${idPrefix}-${option.value}`
        return (
          <Field key={option.value} orientation="horizontal">
            <Checkbox
              id={id}
              checked={values.includes(option.value)}
              onCheckedChange={(checked) =>
                onChange(
                  checked ? [...values, option.value] : values.filter((v) => v !== option.value),
                )
              }
            />
            <FieldLabel htmlFor={id} className="font-normal">
              {option.label}
            </FieldLabel>
          </Field>
        )
      })}
    </div>
  )
}

/** Markets are a short store-level list, fetched only when a market filter is on screen. */
function MarketFilterValues({
  values,
  onChange,
}: {
  values: string[]
  onChange: (values: string[]) => void
}) {
  const { markets } = useAllMarkets()
  return <MarketMultiCombobox markets={markets} value={values} onValueChange={onChange} />
}

function OptionSelect({
  items,
  value,
  onValueChange,
  label,
  disabled,
  inline = false,
}: {
  items: Array<{ value: string; label: string }>
  value: string | null
  onValueChange: (value: string) => void
  label: string
  disabled?: boolean
  /** Toolbar look: as wide as its text, with the label inside. */
  inline?: boolean
}) {
  return (
    <Select items={items} value={value} onValueChange={onValueChange} disabled={disabled}>
      <SelectTrigger
        aria-label={label}
        size={inline ? 'sm' : 'default'}
        className={cn(inline && 'w-auto max-w-full')}
      >
        {inline && <span className="text-muted-foreground">{label}</span>}
        <SelectValue />
      </SelectTrigger>
      <SelectContent>
        {items.map((option) => (
          <SelectItem key={option.value} value={option.value}>
            {option.label}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  )
}

/**
 * Channels are a short store-level list, so the picker opens with every one of
 * them rather than waiting for the merchant to type a search that matches.
 */
function ChannelFilterValues({
  values,
  onChange,
}: {
  values: string[]
  onChange: (values: string[]) => void
}) {
  const { data } = useChannels()

  return (
    <ResourceMultiAutocomplete
      {...channelAutocompleteProps('report-filter-channel')}
      initialItems={data?.data}
      value={values}
      onChange={onChange}
    />
  )
}
