import type { CurrencyCode } from '@spree/core'
import {
  Alert,
  AlertDescription,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Dialog,
  DialogBody,
  DialogContent,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  Field,
  FieldContent,
  FieldDescription,
  FieldGroup,
  FieldLabel,
  Input,
  Progress,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Skeleton,
  StatusBadge,
  Switch,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  useConfirm,
  WizardProgress,
} from '@spree/dashboard-ui'
import {
  AlertTriangleIcon,
  CheckCircle2Icon,
  ChevronLeftIcon,
  ChevronRightIcon,
  CircleAlertIcon,
  DownloadIcon,
  InfoIcon,
  RotateCcwIcon,
  XIcon,
} from '@spree/dashboard-ui/icons'
import { useEffect, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { PanelImport, PanelImportOption, PanelImportRow } from '../api-client'
import {
  canUpdateImport,
  isImportActive,
  useCompleteMapping,
  useDownloadImportOriginal,
  useImport,
  useImportPresets,
  useImportRows,
  useRetryFailedRows,
  useUpdateImport,
} from '../hooks/use-import'
import { importTypeLabel } from '../lib/import-types'
import { CurrencySelect } from './currency-select'

const NOT_MAPPED = '__not_mapped__'
const NO_PRESET = '__no_preset__'

// One mutation for the whole wizard, so a save still in flight (a preset,
// a switch) holds back the step that would start the import.
type UpdateImportMutation = ReturnType<typeof useUpdateImport>

interface ImportWizardDialogProps {
  /** Prefixed id of the import to drive; `null` keeps the dialog closed. */
  importId: string | null
  onClose: () => void
  /**
   * Sends the user to the records the import wrote, once it has finished.
   *
   * Injected rather than routed here: each panel files its catalog under its
   * own route tree, and a component that navigated by itself would only work
   * in the one it was written for. Omit it and the button is not rendered —
   * the import is still complete, there is simply nowhere named to go.
   */
  onViewRecords?: (type: string | null, imp: PanelImport) => void
}

/**
 * Full-window wizard for one import — mapping → progress → results as states
 * of a single edge-to-edge dialog (same shell as the bulk price editor).
 * "Deeper into this thing", not "leave this thing": the page behind keeps its
 * state, and closing mid-processing is safe — the import continues server-side
 * and reopens from the history page (or the same `?import=` URL).
 */
export function ImportWizardDialog({ importId, onClose, onViewRecords }: ImportWizardDialogProps) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  // Only the mapping step holds anything unsaved. Once the import is running
  // the work is server-side, so closing then is safe and asking would nag.
  const [mappingUnsaved, setMappingUnsaved] = useState(false)
  async function requestClose() {
    if (mappingUnsaved) {
      const discard = await confirm({
        title: t('admin.components.wizard.discard_title'),
        message: t('admin.components.wizard.discard_message'),
        confirmLabel: t('admin.components.wizard.discard_confirm'),
        cancelLabel: t('admin.components.wizard.discard_cancel'),
        variant: 'destructive',
      })
      if (!discard) return
    }
    onClose()
  }

  return (
    <Dialog
      open={!!importId}
      onOpenChange={(next, details) => {
        if (next) return
        if (details?.reason === 'escape-key' || details?.reason === 'outside-press') {
          void requestClose()
          return
        }
        onClose()
      }}
      modal
    >
      <DialogContent fullScreen showCloseButton={false}>
        {importId && (
          <ImportWizard
            importId={importId}
            onClose={requestClose}
            onViewRecords={onViewRecords}
            onMappingDirtyChange={setMappingUnsaved}
          />
        )}
      </DialogContent>
    </Dialog>
  )
}

function ImportWizard({
  importId,
  onClose,
  onViewRecords,
  onMappingDirtyChange,
}: {
  importId: string
  onClose: () => void
  onViewRecords?: (type: string | null, imp: PanelImport) => void
  /** Reports whether the mapping has edits the dialog should protect. */
  onMappingDirtyChange?: (dirty: boolean) => void
}) {
  const { t } = useTranslation()
  const { data: imp, isLoading, isError, refetch } = useImport(importId)
  const downloadOriginal = useDownloadImportOriginal()
  // Explicit retry marker: the processing card must not infer a retry pass
  // from row totals (they look identical in the last poll tick of a first
  // pass that ends with failures).
  const [retryRequested, setRetryRequested] = useState(false)
  const completeMapping = useCompleteMapping(importId)
  const updateImport = useUpdateImport(importId)
  // Without an update endpoint the panel starts the import from the mapping,
  // as before the review step existed.
  const reviewable = canUpdateImport()
  const [stage, setStage] = useState<'map' | 'review'>('map')
  const [assignments, setAssignments] = useState<MappingAssignments>({})
  const [optionValues, setOptionValues] = useState<Record<string, string>>({})

  // Seeded once per import and preset. The query is stale immediately, so a
  // refetch on window focus hands back a new object; re-seeding on that would
  // throw away a mapping the merchant is part-way through. Switching the
  // preset maps the file again on the server, so that does re-seed.
  const seededFor = useRef<string | null>(null)
  useEffect(() => {
    if (!imp) return
    const key = `${imp.id}:${imp.preset ?? ''}`
    if (seededFor.current === key) return
    seededFor.current = key
    setAssignments(initialAssignments(imp))
    setOptionValues(imp.options ?? {})
  }, [imp])

  const isMapping = imp?.status === 'mapping'

  useEffect(() => {
    if (!onMappingDirtyChange) return
    const edited =
      !!imp &&
      imp.status === 'mapping' &&
      Object.entries(initialAssignments(imp)).some(
        ([field, column]) => (assignments[field] ?? null) !== (column ?? null),
      )
    onMappingDirtyChange(edited)
  }, [imp, assignments, onMappingDirtyChange])
  const isCompleted = imp?.status === 'completed'
  const missingRequired = imp && isMapping ? missingRequiredFields(imp, assignments) : []
  const missingOptions =
    imp && isMapping
      ? (imp.available_options ?? []).filter((o) => o.required && !optionValues[o.name])
      : []
  const retryMutation = useRetryFailedRows(importId)
  const reviewing = reviewable && isMapping && stage === 'review'

  function mappingParams(target: PanelImport) {
    return target.schema_fields.map((field) => ({
      schema_field: field.name,
      file_column: assignments[field.name] ?? null,
    }))
  }

  function handleReview() {
    if (!imp) return
    updateImport.mutate(
      { mappings: mappingParams(imp), options: optionValues },
      { onSuccess: () => setStage('review') },
    )
  }

  function handleStartImport() {
    if (!imp) return
    completeMapping.mutate({ mappings: mappingParams(imp) })
  }

  const showFailedRows =
    !!imp && imp.failed_rows_count > 0 && (isImportActive(imp.status) || imp.status === 'completed')

  return (
    <>
      <DialogHeader className="h-14 shrink-0 flex-row items-center gap-3 space-y-0 border-b border-border-subtle bg-background px-4 py-0">
        <div className="flex min-w-0 items-center gap-3">
          <DialogTitle className="truncate text-base">
            {t('admin.imports.wizard_title')}
          </DialogTitle>
          {imp && (
            <>
              <span aria-hidden className="h-4 w-px shrink-0 bg-border" />
              <span className="truncate text-muted-foreground text-base">
                {`${importTypeLabel(imp.type)} · ${imp.number}`}
              </span>
            </>
          )}
        </div>
        <div className="ms-auto flex shrink-0 items-center gap-2">
          {imp && (
            <StatusBadge status={imp.status} label={t(`admin.imports.status.${imp.status}`)} />
          )}
          {/* Keyed on the filename rather than the URL: a client that serves
              the file from its own endpoint may send no `original_file_url`
              (the download hook falls back to `imports().downloadUrl`), but an
              import with nothing attached must still not offer a download —
              that endpoint answers 422. */}
          {imp?.original_filename && (
            <Button
              type="button"
              size="icon-sm"
              variant="ghost"
              onClick={() => downloadOriginal.mutate(imp)}
              disabled={downloadOriginal.isPending}
              aria-label={t('admin.imports.download_original')}
            >
              <DownloadIcon />
            </Button>
          )}
          <Button
            type="button"
            size="icon-sm"
            variant="ghost"
            onClick={onClose}
            aria-label={t('admin.actions.close')}
          >
            <XIcon />
          </Button>
        </div>
      </DialogHeader>

      {/* The body itself does not scroll: the rail stays put while the step's
          own column scrolls, so a long mapping table never carries the
          progress list off-screen. */}
      <DialogBody className="flex min-h-0 flex-1 gap-8 overflow-hidden p-0">
        <StepIndicator
          status={imp?.status ?? 'mapping'}
          reviewable={reviewable}
          reviewing={reviewing}
        />
        <div className="flex min-w-0 flex-1 flex-col gap-4 overflow-y-auto py-8 pe-8 ps-8 md:ps-0">
          {isError ? (
            <div className="flex flex-col items-center gap-3 py-12 text-center">
              <AlertTriangleIcon className="size-8 text-destructive" />
              <p className="text-muted-foreground text-base">{t('admin.imports.load_failed')}</p>
              <Button variant="outline" onClick={() => refetch()}>
                {t('admin.imports.try_again')}
              </Button>
            </div>
          ) : isLoading || !imp ? (
            <>
              <Skeleton className="h-6 w-64" />
              <Skeleton className="h-40 w-full" />
            </>
          ) : (
            <>
              {imp.status === 'mapping' && !reviewing && (
                <>
                  <SourceCard
                    imp={imp}
                    updateImport={updateImport}
                    optionValues={optionValues}
                    setOptionValues={setOptionValues}
                  />
                  {/* Locked while the review request saves, so what the review
                      shows is what the merchant last saw. */}
                  <MappingStep
                    imp={imp}
                    assignments={assignments}
                    setAssignments={setAssignments}
                    disabled={updateImport.isPending}
                    error={updateImport.error ?? completeMapping.error}
                  />
                </>
              )}
              {reviewing && (
                <ReviewStep
                  imp={imp}
                  updateImport={updateImport}
                  error={completeMapping.error ?? updateImport.error}
                />
              )}
              {isImportActive(imp.status) && (
                <ProcessingCard imp={imp} retryPass={retryRequested} />
              )}
              {imp.status === 'completed' && <ResultsCard imp={imp} />}
              {imp.status === 'failed' && <FailedCard imp={imp} />}
              {showFailedRows && <FailedRowsCard imp={imp} />}
            </>
          )}
        </div>
      </DialogBody>

      {/* Every step's action lives here rather than at the end of its card:
          a long mapping table or failed-rows list would otherwise push the
          button below the fold. */}
      {(isMapping || isCompleted) && imp && (
        <DialogFooter className="h-16 shrink-0 flex-row items-center justify-between border-border-subtle bg-background px-4 py-0 sm:justify-between">
          <span className="text-muted-foreground text-base">
            {isMapping && !reviewing && missingRequired.length > 0
              ? t('admin.imports.mapping.missing_required', {
                  fields: missingRequired.map((f) => f.label).join(', '),
                })
              : isMapping && !reviewing && missingOptions.length > 0
                ? t('admin.imports.options.missing', {
                    options: missingOptions.map((o) => o.label).join(', '),
                  })
                : null}
          </span>

          {isMapping && reviewable && !reviewing ? (
            <Button
              onClick={handleReview}
              disabled={
                missingRequired.length > 0 || missingOptions.length > 0 || updateImport.isPending
              }
            >
              {updateImport.isPending
                ? t('admin.imports.review.saving')
                : t('admin.imports.review.continue')}
            </Button>
          ) : isMapping ? (
            <div className="flex items-center gap-2">
              {reviewing && (
                <Button variant="outline" onClick={() => setStage('map')}>
                  <ChevronLeftIcon className="size-4" />
                  {t('admin.imports.review.back')}
                </Button>
              )}
              <Button
                onClick={handleStartImport}
                disabled={
                  missingRequired.length > 0 || completeMapping.isPending || updateImport.isPending
                }
              >
                {completeMapping.isPending
                  ? t('admin.imports.mapping.starting')
                  : t('admin.imports.mapping.start')}
              </Button>
            </div>
          ) : (
            <div className="flex items-center gap-2">
              {imp.failed_rows_count > 0 && (
                <Button
                  variant="outline"
                  onClick={() =>
                    retryMutation.mutate(undefined, { onSuccess: () => setRetryRequested(true) })
                  }
                  disabled={retryMutation.isPending}
                >
                  <RotateCcwIcon className="size-4" />
                  {retryMutation.isPending
                    ? t('admin.imports.results.retrying')
                    : t('admin.imports.results.retry_failed', { failed: imp.failed_rows_count })}
                </Button>
              )}
              {onViewRecords && (
                <Button
                  onClick={() => {
                    onClose()
                    onViewRecords(imp.type, imp)
                  }}
                >
                  {t('admin.imports.results.view_records', { type: importTypeLabel(imp.type) })}
                </Button>
              )}
            </div>
          )}
        </DialogFooter>
      )}
    </>
  )
}

// ---------------------------------------------------------------------------
// Step indicator — Map fields → Process rows → Complete, mirroring the legacy
// wizard's three steps.
// ---------------------------------------------------------------------------

function StepIndicator({
  status,
  reviewable,
  reviewing,
}: {
  status: string
  reviewable: boolean
  reviewing: boolean
}) {
  const { t } = useTranslation()

  const steps = reviewable
    ? (['map_fields', 'review', 'process_rows', 'complete'] as const)
    : (['map_fields', 'process_rows', 'complete'] as const)
  // A failed import stays on the processing step — it never completed.
  const current =
    status === 'mapping'
      ? reviewing
        ? 'review'
        : 'map_fields'
      : isImportActive(status) || status === 'failed'
        ? 'process_rows'
        : 'complete'

  return (
    <WizardProgress
      className="hidden w-56 shrink-0 py-8 ps-8 md:flex"
      current={current}
      steps={steps.map((step) => ({ key: step, label: t(`admin.imports.steps.${step}`) }))}
    />
  )
}

// ---------------------------------------------------------------------------
// Source — the detected platform export and the options the file cannot carry
// ---------------------------------------------------------------------------

function SourceCard({
  imp,
  updateImport,
  optionValues,
  setOptionValues,
}: {
  imp: PanelImport
  updateImport: UpdateImportMutation
  optionValues: Record<string, string>
  setOptionValues: React.Dispatch<React.SetStateAction<Record<string, string>>>
}) {
  const { t } = useTranslation()
  const { data: presets } = useImportPresets(imp.type)
  const options = imp.available_options ?? []
  const presetList = presets?.data ?? []
  const current = presetList.find((preset) => preset.key === imp.preset)

  if (presetList.length === 0 && options.length === 0 && !imp.previous_import_id) return null

  const presetItems = [
    { value: NO_PRESET, label: t('admin.imports.preset.none') },
    ...presetList.map((preset) => ({
      value: preset.key,
      label: t('admin.imports.preset.export', {
        preset: preset.label,
        type: importTypeLabel(imp.type).toLowerCase(),
      }),
    })),
  ]

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.imports.preset.title')}</CardTitle>
        {current && (
          <p className="text-muted-foreground text-base">
            {t('admin.imports.preset.detected', {
              preset: current.label,
              type: importTypeLabel(imp.type).toLowerCase(),
            })}
          </p>
        )}
      </CardHeader>
      <CardContent>
        <FieldGroup>
          {imp.previous_import_id && (
            <Alert>
              <InfoIcon />
              <AlertDescription>{t('admin.imports.preset.carried_over')}</AlertDescription>
            </Alert>
          )}
          {presetList.length > 0 && (
            <Field>
              <FieldLabel htmlFor="import-preset">{t('admin.imports.preset.label')}</FieldLabel>
              <Select
                items={presetItems}
                value={imp.preset ?? NO_PRESET}
                disabled={updateImport.isPending}
                onValueChange={(value) =>
                  updateImport.mutate({ preset: value === NO_PRESET ? '' : (value as string) })
                }
              >
                <SelectTrigger id="import-preset" className="w-full sm:w-80">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {presetItems.map((item) => (
                    <SelectItem key={item.value} value={item.value}>
                      {item.label}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </Field>
          )}
          {options.map((option) => (
            <ImportOptionField
              key={option.name}
              imp={imp}
              option={option}
              value={optionValues[option.name] ?? ''}
              disabled={updateImport.isPending}
              onChange={(value) =>
                setOptionValues((previous) => ({ ...previous, [option.name]: value }))
              }
            />
          ))}
        </FieldGroup>
      </CardContent>
    </Card>
  )
}

function ImportOptionField({
  imp,
  option,
  value,
  disabled,
  onChange,
}: {
  imp: PanelImport
  option: PanelImportOption
  value: string
  disabled?: boolean
  onChange: (value: string) => void
}) {
  const id = `import-option-${option.name}`
  const help = option.help ? <FieldDescription>{option.help}</FieldDescription> : null

  if (option.type === 'boolean') {
    return (
      <Field orientation="horizontal">
        <Switch
          id={id}
          checked={value === 'true'}
          disabled={disabled}
          onCheckedChange={(checked) => onChange(checked ? 'true' : 'false')}
        />
        <FieldContent>
          <FieldLabel htmlFor={id}>{option.label}</FieldLabel>
          {help}
        </FieldContent>
      </Field>
    )
  }

  const choices = (imp.option_choices ?? []).filter((choice) => choice.option === option.name)

  return (
    <Field>
      <FieldLabel htmlFor={id}>{option.label}</FieldLabel>
      {option.type === 'currency' ? (
        <CurrencySelect
          id={id}
          value={value as CurrencyCode}
          disabled={disabled}
          onChange={(currency) => onChange(currency)}
          triggerClassName="w-full sm:w-80"
        />
      ) : option.type === 'select' ? (
        <Select
          items={choices}
          value={value}
          disabled={disabled}
          onValueChange={(next) => onChange((next as string) ?? '')}
        >
          <SelectTrigger id={id} className="w-full sm:w-80">
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            {choices.map((choice) => (
              <SelectItem key={choice.value} value={choice.value}>
                {choice.label}
              </SelectItem>
            ))}
          </SelectContent>
        </Select>
      ) : (
        <Input
          id={id}
          className="sm:w-80"
          value={value}
          disabled={disabled}
          onChange={(event) => onChange(event.target.value)}
        />
      )}
      {help}
    </Field>
  )
}

// ---------------------------------------------------------------------------
// Review — the whole-file check and the switches, before anything is written
// ---------------------------------------------------------------------------

function ReviewStep({
  imp,
  updateImport,
  error,
}: {
  imp: PanelImport
  updateImport: UpdateImportMutation
  error?: Error | null
}) {
  const { t } = useTranslation()
  const scan = imp.scan
  const problems = imp.preflight_problems ?? []
  const sample = imp.preflight_sample ?? null

  return (
    <>
      <Card>
        <CardHeader>
          <CardTitle>{t('admin.imports.review.title')}</CardTitle>
        </CardHeader>
        <CardContent className="flex flex-col gap-4">
          {!scan || scan.status === 'running' ? (
            <div className="flex flex-col gap-2">
              <p className="text-muted-foreground text-base">
                {t('admin.imports.review.checking')}
              </p>
              <Skeleton className="h-5 w-64" />
            </div>
          ) : scan.status === 'failed' ? (
            <Alert variant="destructive">
              <CircleAlertIcon />
              <AlertDescription>
                {t('admin.imports.review.scan_failed', { error: scan.error ?? '' })}
              </AlertDescription>
            </Alert>
          ) : (
            <>
              <p className="text-base">
                {t('admin.imports.review.records', {
                  count: scan.records_count ?? 0,
                  rows: (scan.rows_count ?? 0).toLocaleString(),
                })}
                {scan.new_count != null && scan.existing_count != null && (
                  <span className="text-muted-foreground">
                    {' · '}
                    {t('admin.imports.review.new', { count: scan.new_count })}
                    {' · '}
                    {t('admin.imports.review.existing', { count: scan.existing_count })}
                  </span>
                )}
              </p>
              {problems.length > 0 ? (
                <Alert variant="destructive">
                  <AlertTriangleIcon />
                  <AlertDescription>
                    <p className="font-medium">{t('admin.imports.review.problems_title')}</p>
                    <ul className="list-disc ps-4">
                      {problems.map((problem) => (
                        <li key={`${problem.code}-${problem.message}`}>
                          {problem.message}
                          {problem.rows.length > 0 &&
                            ` ${t('admin.imports.review.problem_rows', { rows: problem.rows.join(', ') })}`}
                        </li>
                      ))}
                    </ul>
                  </AlertDescription>
                </Alert>
              ) : (
                <p className="text-muted-foreground text-base">
                  {t('admin.imports.review.no_problems')}
                </p>
              )}
            </>
          )}
        </CardContent>
      </Card>

      {sample && Object.keys(sample).length > 0 && (
        <Card>
          <CardHeader>
            <CardTitle>{t('admin.imports.review.sample_title')}</CardTitle>
          </CardHeader>
          <CardContent className="p-0">
            <Table>
              <TableBody>
                {Object.entries(sample).map(([field, value]) => (
                  <TableRow key={field}>
                    <TableCell className="w-56 text-muted-foreground">
                      {imp.schema_fields.find((f) => f.name === field)?.label ?? field}
                    </TableCell>
                    <TableCell className="max-w-96 truncate">{String(value)}</TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </CardContent>
        </Card>
      )}

      <Card>
        <CardContent>
          <FieldGroup>
            <Field orientation="horizontal">
              <Switch
                id="import-notify"
                checked={!imp.skip_events}
                disabled={updateImport.isPending}
                onCheckedChange={(checked) => updateImport.mutate({ skip_events: !checked })}
              />
              <FieldContent>
                <FieldLabel htmlFor="import-notify">{t('admin.imports.review.notify')}</FieldLabel>
                <FieldDescription>{t('admin.imports.review.notify_help')}</FieldDescription>
              </FieldContent>
            </Field>
            <Field orientation="horizontal">
              <Switch
                id="import-update-existing"
                checked={imp.update_existing !== false}
                disabled={updateImport.isPending}
                onCheckedChange={(checked) => updateImport.mutate({ update_existing: checked })}
              />
              <FieldContent>
                <FieldLabel htmlFor="import-update-existing">
                  {t('admin.imports.review.update_existing')}
                </FieldLabel>
                <FieldDescription>
                  {t('admin.imports.review.update_existing_help')}
                </FieldDescription>
              </FieldContent>
            </Field>
          </FieldGroup>
        </CardContent>
      </Card>

      {error && (
        <Alert variant="destructive">
          <CircleAlertIcon />
          <AlertDescription>{error.message}</AlertDescription>
        </Alert>
      )}
    </>
  )
}

// ---------------------------------------------------------------------------
// Mapping step
// ---------------------------------------------------------------------------

/** Which schema field each CSV column feeds, keyed by field name. */
export type MappingAssignments = Record<string, string | null>

export function initialAssignments(imp: PanelImport): MappingAssignments {
  return Object.fromEntries(imp.mappings.map((m) => [m.schema_field, m.file_column]))
}

export function missingRequiredFields(imp: PanelImport, assignments: MappingAssignments) {
  return imp.schema_fields.filter((f) => f.required && !assignments[f.name])
}

/**
 * The mapping table. Assignments live in the wizard rather than here, because
 * the action that submits them sits in the wizard's footer — a long column
 * list would otherwise bury the button below the fold.
 */
function MappingStep({
  imp,
  assignments,
  setAssignments,
  disabled,
  error,
}: {
  imp: PanelImport
  assignments: MappingAssignments
  setAssignments: React.Dispatch<React.SetStateAction<MappingAssignments>>
  disabled?: boolean
  /** Failure from the footer's submit, rendered beside the fields it concerns. */
  error?: Error | null
}) {
  const { t } = useTranslation()

  const headerOptions = (current: string | null) => [
    { value: NOT_MAPPED, label: t('admin.imports.mapping.not_mapped'), disabled: false },
    ...imp.csv_headers.map((header) => ({
      value: header,
      label: header,
      // A file column can feed only one field — mirror the server's
      // uniqueness validation instead of 422-ing on submit.
      disabled: header !== current && Object.values(assignments).includes(header),
    })),
  ]

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.imports.mapping.title')}</CardTitle>
        <p className="text-muted-foreground text-base">
          {t('admin.imports.mapping.description', { type: importTypeLabel(imp.type) })}
        </p>
      </CardHeader>
      <CardContent className="flex flex-col gap-4 p-0">
        <div className="overflow-x-auto">
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>{t('admin.imports.mapping.field')}</TableHead>
                <TableHead>{t('admin.imports.mapping.file_column')}</TableHead>
                <TableHead>{t('admin.imports.mapping.sample')}</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {imp.schema_fields.map((field) => {
                const current = assignments[field.name] ?? null
                const options = headerOptions(current)
                const sample = current ? (imp.sample_row[current] ?? '') : ''

                return (
                  <TableRow key={field.name}>
                    <TableCell>
                      <span className="inline-flex items-center gap-2">
                        {field.label}
                        {field.required && (
                          <Badge variant="outline">{t('admin.imports.mapping.required')}</Badge>
                        )}
                      </span>
                    </TableCell>
                    <TableCell className="w-72">
                      <Select
                        items={options}
                        value={current ?? NOT_MAPPED}
                        disabled={disabled}
                        onValueChange={(value) =>
                          setAssignments((prev) => ({
                            ...prev,
                            [field.name]: value === NOT_MAPPED ? null : (value as string),
                          }))
                        }
                      >
                        <SelectTrigger className="w-full">
                          <SelectValue />
                        </SelectTrigger>
                        <SelectContent>
                          {options.map((option) => (
                            <SelectItem
                              key={option.value}
                              value={option.value}
                              disabled={option.disabled}
                            >
                              {option.label}
                            </SelectItem>
                          ))}
                        </SelectContent>
                      </Select>
                    </TableCell>
                    <TableCell className="max-w-48 truncate text-muted-foreground text-base">
                      {sample}
                    </TableCell>
                  </TableRow>
                )
              })}
            </TableBody>
          </Table>
        </div>

        {error && (
          <Alert variant="destructive">
            <CircleAlertIcon />
            <AlertDescription>{error.message}</AlertDescription>
          </Alert>
        )}
      </CardContent>
    </Card>
  )
}

// ---------------------------------------------------------------------------
// Processing
// ---------------------------------------------------------------------------

// `retryPass` is the wizard's explicit marker that the user triggered a
// failed-rows retry: every row is already terminal then, so the bar would sit
// at 100% — show the shrinking failed count instead.
function ProcessingCard({ imp, retryPass }: { imp: PanelImport; retryPass: boolean }) {
  const { t } = useTranslation()

  const total = imp.rows_count
  const processed = imp.completed_rows_count + imp.failed_rows_count + (imp.skipped_rows_count ?? 0)
  const preparing = total === 0
  const percent = preparing ? 0 : Math.min(100, Math.round((processed / total) * 100))

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.imports.processing.title')}</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-3">
        {/* value={null} = Base UI's indeterminate state while rows are created */}
        <Progress value={preparing ? null : percent} />

        <p className="text-base">
          {preparing ? (
            t('admin.imports.processing.preparing')
          ) : retryPass && imp.failed_rows_count > 0 ? (
            t('admin.imports.processing.retrying', { remaining: imp.failed_rows_count })
          ) : (
            <>
              {t('admin.imports.processing.progress', {
                processed: processed.toLocaleString(),
                total: total.toLocaleString(),
              })}
              {imp.failed_rows_count > 0 && (
                <span className="text-destructive">
                  {' · '}
                  {t('admin.imports.processing.failed_count', { failed: imp.failed_rows_count })}
                </span>
              )}
            </>
          )}
        </p>

        <p className="text-muted-foreground text-base">{t('admin.imports.processing.note')}</p>
      </CardContent>
    </Card>
  )
}

// ---------------------------------------------------------------------------
// Results / file-level failure
// ---------------------------------------------------------------------------

function ResultsCard({ imp }: { imp: PanelImport }) {
  const { t } = useTranslation()

  return (
    <Card>
      <CardContent className="flex flex-col items-center gap-3 py-8 text-center">
        <CheckCircle2Icon className="size-10 text-success" />
        <p className="font-medium">{t('admin.imports.results.completed_title')}</p>
        <p className="text-muted-foreground text-base">
          {t('admin.imports.results.summary', {
            completed: imp.completed_rows_count.toLocaleString(),
            failed: imp.failed_rows_count.toLocaleString(),
          })}
          {(imp.skipped_rows_count ?? 0) > 0 &&
            ` · ${t('admin.imports.results.skipped', { skipped: imp.skipped_rows_count?.toLocaleString() })}`}
        </p>
      </CardContent>
    </Card>
  )
}

function FailedCard({ imp }: { imp: PanelImport }) {
  const { t } = useTranslation()

  return (
    <Card>
      <CardContent className="flex flex-col items-center gap-3 py-8 text-center">
        <AlertTriangleIcon className="size-10 text-destructive" />
        <p className="font-medium">{t('admin.imports.failed.title')}</p>
        <p className="text-muted-foreground text-base">{t('admin.imports.failed.description')}</p>
        {imp.processing_errors && (
          <code className="max-w-full overflow-x-auto rounded-md bg-muted p-3 text-left text-xs">
            {imp.processing_errors}
          </code>
        )}
      </CardContent>
    </Card>
  )
}

// ---------------------------------------------------------------------------
// Failed rows report
// ---------------------------------------------------------------------------

function FailedRowsCard({ imp }: { imp: PanelImport }) {
  const { t } = useTranslation()
  const [page, setPage] = useState(1)
  const { data, isPending, isError, refetch } = useImportRows(
    imp.id,
    { status_eq: 'failed', sort: 'row_number', page },
    { poll: isImportActive(imp.status) },
  )

  const rows = data?.data ?? []
  const meta = data?.meta

  // Retrying shrinks the failure set — an out-of-range page would otherwise
  // return an empty list with no way back.
  useEffect(() => {
    if (meta && page > Math.max(meta.pages, 1)) {
      setPage(Math.max(meta.pages, 1))
    }
  }, [meta, page])

  // Distinguish "nothing failed" (hide the card) from "couldn't load" and
  // "still loading" — the report must not silently disappear.
  if (!isPending && !isError && rows.length === 0) return null

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.imports.failed_rows.title')}</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-3 p-0">
        {isError ? (
          <div className="flex items-center gap-3 p-4">
            <AlertTriangleIcon className="size-4 shrink-0 text-destructive" />
            <span className="text-muted-foreground text-base">
              {t('admin.imports.load_failed')}
            </span>
            <Button variant="outline" size="sm" onClick={() => refetch()}>
              {t('admin.imports.try_again')}
            </Button>
          </div>
        ) : isPending ? (
          <div className="flex flex-col gap-2 p-4">
            <Skeleton className="h-5 w-full" />
            <Skeleton className="h-5 w-2/3" />
          </div>
        ) : (
          <>
            <div className="overflow-x-auto">
              <Table>
                <TableHeader>
                  <TableRow>
                    <TableHead className="w-16">
                      {t('admin.imports.failed_rows.row_number')}
                    </TableHead>
                    <TableHead>{t('admin.imports.failed_rows.error')}</TableHead>
                    <TableHead className="w-32" />
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {rows.map((row) => (
                    <FailedRow key={row.id} row={row} />
                  ))}
                </TableBody>
              </Table>
            </div>

            {meta && meta.pages > 1 && (
              <div className="flex items-center justify-end gap-2 px-4 pb-4">
                <Button
                  variant="outline"
                  size="sm"
                  disabled={page <= 1}
                  onClick={() => setPage((p) => Math.max(1, p - 1))}
                  aria-label={t('admin.imports.failed_rows.prev_page')}
                >
                  <ChevronLeftIcon className="size-4" />
                </Button>
                <span className="text-muted-foreground text-base">
                  {page} / {meta.pages}
                </span>
                <Button
                  variant="outline"
                  size="sm"
                  disabled={page >= meta.pages}
                  onClick={() => setPage((p) => p + 1)}
                  aria-label={t('admin.imports.failed_rows.next_page')}
                >
                  <ChevronRightIcon className="size-4" />
                </Button>
              </div>
            )}
          </>
        )}
      </CardContent>
    </Card>
  )
}

function FailedRow({ row }: { row: PanelImportRow }) {
  const { t } = useTranslation()
  const [expanded, setExpanded] = useState(false)

  return (
    <>
      <TableRow>
        <TableCell className="text-muted-foreground">{row.row_number}</TableCell>
        <TableCell className="text-destructive text-base">
          {String(row.validation_errors ?? '')}
        </TableCell>
        <TableCell className="text-right">
          <Button variant="ghost" size="sm" onClick={() => setExpanded((e) => !e)}>
            {expanded
              ? t('admin.imports.failed_rows.hide_data')
              : t('admin.imports.failed_rows.view_data')}
          </Button>
        </TableCell>
      </TableRow>
      {expanded && (
        <TableRow>
          <TableCell colSpan={3}>
            <div className="overflow-x-auto rounded-md bg-muted p-3">
              <code className="whitespace-pre-wrap text-xs">
                {JSON.stringify(row.data, null, 2)}
              </code>
            </div>
          </TableCell>
        </TableRow>
      )}
    </>
  )
}
