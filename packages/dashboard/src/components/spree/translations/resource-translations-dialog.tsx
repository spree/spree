import {
  type ResourceTranslations,
  type ResourceTranslationsNode,
  SpreeError,
  type TranslatableField,
  type TranslationBatchEntry,
} from '@spree/admin-sdk'
import type { LocaleCode } from '@spree/core'
import { adminClient } from '@spree/dashboard-core'
import {
  Button,
  cn,
  Dialog,
  DialogBody,
  DialogContent,
  DialogHeader,
  DialogTitle,
  RichTextEditor,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Skeleton,
  sameRichText,
  Textarea,
  toastManager,
  useConfirm,
} from '@spree/dashboard-ui'
import { XIcon } from '@spree/dashboard-ui/icons'
import DOMPurify from 'dompurify'
import { useCallback, useEffect, useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import {
  type TranslatableResourceType,
  useInvalidateTranslations,
  useLocaleName,
  useResourceTranslations,
} from '../../../hooks/use-translations'
import { NoLocalesEmpty } from './no-locales-empty'

/**
 * Universal field-label resolver. The matrix carries each row's public
 * `resource_type` (`product`, `category`, `option_type`, `option_value`), so a
 * single dynamic lookup `admin.fields.<resourceType>.<field>.label` with a
 * cross-resource fallback covers every resource — no per-resource resolver.
 */
function fieldLabel(
  t: ReturnType<typeof useTranslation>['t'],
  resourceType: string,
  field: TranslatableField,
): string {
  return t([`admin.fields.${resourceType}.${field.key}.label`, `admin.fields.${field.key}.label`], {
    defaultValue: field.key,
  })
}

/** One editable row in the grid: a translatable entity (the resource itself or
 *  a nested child like an option value). */
export interface TranslationRow {
  resourceType: string
  resourceId: string
  /** Visual nesting depth (0 = root, 1 = child). */
  indent: number
  fields: TranslatableField[]
  /** locale → field → stored value (null/absent = untranslated). */
  translations: Partial<Record<LocaleCode, Record<string, string | number | null>>>
  /** Optional override for the left-column label (e.g. a value's own label).
   *  When omitted the field's i18n label is used (single-field rows). */
  rowLabel?: string
}

interface ResourceTranslationsDialogProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  /** Public resource token, e.g. `product`, `category`, `option_type`. */
  resourceType: TranslatableResourceType
  /** Prefixed id of the resource being translated. */
  resourceId: string
  /** Limits the resource's own rows to these field keys; omit to edit every field. */
  fields?: readonly string[]
}

/** One unsaved cell, carrying its own locale so saving never re-parses the key. */
interface CellEdit {
  resourceId: string
  locale: LocaleCode
  field: string
  value: string
}

/** Edits keyed by `${resourceId}::${locale}::${field}`. */
type EditMap = Map<string, CellEdit>
const cellKey = (resourceId: string, locale: LocaleCode, field: string) =>
  `${resourceId}::${locale}::${field}`

/**
 * Generic full-page translations editor. Renders a flat list of translatable
 * rows (the resource plus any nested children) as a spreadsheet — locale
 * dropdown picks the target column, "Original" shows the source. Edits
 * accumulate across locales and rows; one Save batches them into a single
 * atomic `POST /admin/translations/batch`. Products are the degenerate case
 * (rows are one resource's fields); option types add value rows of another
 * resource type. Modeled on Medusa's editor + the bulk price dialog.
 */
export function ResourceTranslationsDialog({
  open,
  onOpenChange,
  resourceType,
  resourceId,
  fields,
}: ResourceTranslationsDialogProps) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const { data, isLoading, isError, refetch } = useResourceTranslations(resourceType, resourceId)
  const invalidateTranslations = useInvalidateTranslations()

  const rows = useMemo(() => (data ? flattenTree(data, fields) : []), [data, fields])
  const targetLocales = useMemo(
    () => (data ? data.supported_locales.filter((l) => l !== data.default_locale) : []),
    [data],
  )

  const [locale, setLocale] = useState<LocaleCode | ''>('')
  const [edits, setEdits] = useState<EditMap>(() => new Map())
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    if (open) {
      setEdits(new Map())
      setLocale('')
    }
  }, [open])

  useEffect(() => {
    if (!locale && targetLocales.length > 0) setLocale(targetLocales[0])
  }, [locale, targetLocales])

  const dirtyCount = edits.size
  const localeName = useLocaleName()

  const handleOpenChange = useCallback(
    async (next: boolean) => {
      if (next || dirtyCount === 0) {
        onOpenChange(next)
        return
      }
      const ok = await confirm({
        title: t('admin.translations.discard_confirm.title'),
        message: t('admin.translations.discard_confirm.message', { count: dirtyCount }),
        variant: 'destructive',
        confirmLabel: t('admin.actions.discard_changes'),
      })
      if (ok) onOpenChange(false)
    },
    [dirtyCount, onOpenChange, confirm, t],
  )

  async function handleSave() {
    if (edits.size === 0) return
    // Group flat edits into one batch entry per (resourceType, resourceId).
    const rowById = new Map(rows.map((r) => [r.resourceId, r]))
    const byResource = new Map<string, TranslationBatchEntry>()
    const sent: CellEdit[] = []
    for (const edit of edits.values()) {
      const { resourceId, locale: loc, field, value } = edit
      const row = rowById.get(resourceId)
      if (!row) continue
      sent.push(edit)
      let entry = byResource.get(resourceId)
      if (!entry) {
        entry = { resource_type: row.resourceType, resource_id: resourceId, values: {} }
        byResource.set(resourceId, entry)
      }
      entry.values[loc] ??= {}
      entry.values[loc][field] = value
    }

    setSaving(true)
    try {
      await adminClient.translations.batch(Array.from(byResource.values()))
      toastManager.add({ type: 'success', title: t('admin.translations.saved') })
      // Clear only what was sent: an edit whose row is gone stays pending
      // rather than being dropped as if saved.
      setEdits((prev) => {
        const out = new Map(prev)
        for (const edit of sent) {
          const key = cellKey(edit.resourceId, edit.locale, edit.field)
          if (out.get(key) === edit) out.delete(key)
        }
        return out
      })
      await refetch()
      await invalidateTranslations()
    } catch (err) {
      // The grid has no form to render inline errors onto, so surface the
      // server's validation message (if any) in the toast rather than the
      // generic fallback.
      const message = err instanceof SpreeError ? err.message : undefined
      toastManager.add({ type: 'error', title: message || t('admin.translations.save_error') })
    } finally {
      setSaving(false)
    }
  }

  const localeItems = useMemo(
    () => targetLocales.map((code) => ({ value: code, label: localeName(code) })),
    [targetLocales, localeName],
  )

  return (
    <Dialog open={open} onOpenChange={handleOpenChange} modal>
      <DialogContent fullScreen showCloseButton={false}>
        <DialogHeader>
          <div className="min-w-0 max-sm:pe-10">
            <DialogTitle className="truncate">{t('admin.translations.title')}</DialogTitle>
            {dirtyCount > 0 && (
              <p className="text-xs text-muted-foreground">
                {t('admin.translations.dirty_summary', { count: dirtyCount })}
              </p>
            )}
          </div>
          <div className="flex items-center gap-2 max-sm:w-full">
            {targetLocales.length > 0 && (
              <Select
                items={localeItems}
                value={locale}
                onValueChange={(next) => {
                  const code = targetLocales.find((candidate) => candidate === next)
                  if (code) setLocale(code)
                }}
              >
                <SelectTrigger
                  size="sm"
                  className="w-40 max-sm:min-w-0 max-sm:flex-1"
                  aria-label={t('admin.translations.locale')}
                >
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {localeItems.map((item) => (
                    <SelectItem key={item.value} value={item.value}>
                      {item.label}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            )}
            {targetLocales.length > 0 && (
              <>
                <Button
                  type="button"
                  size="sm"
                  variant="outline"
                  disabled={dirtyCount === 0 || saving}
                  onClick={() => setEdits(new Map())}
                >
                  {t('admin.actions.discard')}
                </Button>
                <Button
                  type="button"
                  size="sm"
                  disabled={dirtyCount === 0 || saving}
                  onClick={handleSave}
                >
                  {saving ? t('admin.actions.saving') : t('admin.translations.save')}
                </Button>
              </>
            )}
            <Button
              type="button"
              size="icon-sm"
              variant="ghost"
              className="max-sm:absolute max-sm:end-4 max-sm:top-3"
              onClick={() => handleOpenChange(false)}
              aria-label={t('admin.actions.close')}
            >
              <XIcon />
            </Button>
          </div>
        </DialogHeader>
        <DialogBody className="flex min-h-0 flex-1 flex-col overflow-auto p-0">
          {isError ? (
            <p className="p-5 text-base text-destructive" role="alert">
              {t('admin.translations.load_error')}
            </p>
          ) : isLoading || !data ? (
            <Skeleton className="m-5 h-40" />
          ) : targetLocales.length === 0 ? (
            <NoLocalesEmpty className="my-auto" />
          ) : (
            locale && (
              <TranslationGrid
                rows={rows}
                locale={locale}
                localeName={localeName(locale)}
                fieldLabel={(rt, field) => fieldLabel(t, rt, field)}
                edits={edits}
                setEdits={setEdits}
                saving={saving}
              />
            )
          )}
        </DialogBody>
      </DialogContent>
    </Dialog>
  )
}

function TranslationGrid({
  rows,
  locale,
  localeName,
  fieldLabel,
  edits,
  setEdits,
  saving,
}: {
  rows: TranslationRow[]
  locale: LocaleCode
  localeName: string
  fieldLabel: (resourceType: string, field: TranslatableField) => string
  edits: EditMap
  setEdits: React.Dispatch<React.SetStateAction<EditMap>>
  /** Cells are locked while a save is in flight, so no edit races the request. */
  saving: boolean
}) {
  const { t } = useTranslation()

  const cellValue = useCallback(
    (row: TranslationRow, field: string): string => {
      const key = cellKey(row.resourceId, locale, field)
      const edit = edits.get(key)
      if (edit) return edit.value
      const stored = row.translations[locale]?.[field]
      return typeof stored === 'string' ? stored : ''
    },
    [edits, locale],
  )

  const handleChange = useCallback(
    (row: TranslationRow, field: TranslatableField, next: string) => {
      setEdits((prev) => {
        const key = cellKey(row.resourceId, locale, field.key)
        const stored = row.translations[locale]?.[field.key]
        const baseline = typeof stored === 'string' ? stored : ''
        const unchanged = field.type === 'html' ? sameRichText(next, baseline) : next === baseline
        if (unchanged) {
          if (!prev.has(key)) return prev
          const out = new Map(prev)
          out.delete(key)
          return out
        }
        const out = new Map(prev)
        out.set(key, { resourceId: row.resourceId, locale, field: field.key, value: next })
        return out
      })
    },
    [setEdits, locale],
  )

  return (
    <table className="w-full table-fixed border-collapse text-base">
      <colgroup>
        <col className="w-56" />
        <col />
        <col />
      </colgroup>
      <thead className="sticky top-0 z-10 bg-muted">
        <tr className="text-left text-xs text-muted-foreground">
          <th className="border-b border-r px-3 py-2.5 font-medium last:pr-5" />
          <th className="border-b border-r px-3 py-2.5 font-medium last:pr-5">
            {t('admin.translations.original')}
          </th>
          <th className="border-b px-3 py-2.5 font-medium last:pr-5">{localeName}</th>
        </tr>
      </thead>
      <tbody>
        {rows.flatMap((row) =>
          row.fields.map((field) => {
            // Stable cell identifier for aria-label / testid. Root rows are
            // identified by the field key (`name`); child rows (whose field key
            // repeats, e.g. `label`) by their source label so each is unique.
            const cellName =
              row.indent === 0 ? field.key : (row.rowLabel ?? field.source ?? field.key)
            return (
              <tr key={`${row.resourceId}.${field.key}`}>
                <th
                  className="border-b border-r px-3 py-2.5 text-left align-top font-medium"
                  style={{ paddingLeft: `${1.25 + row.indent}rem` }}
                >
                  {row.rowLabel ?? fieldLabel(row.resourceType, field)}
                </th>
                {isRichSource(field) ? (
                  <td
                    className={cn(
                      'border-b border-r px-3 py-2.5 align-top text-muted-foreground',
                      SOURCE_PROSE,
                    )}
                    data-testid={`source-${cellName}`}
                    // biome-ignore lint/security/noDangerouslySetInnerHtml: sanitized by DOMPurify in sanitizeSource
                    dangerouslySetInnerHTML={{ __html: sanitizeSource(field.source ?? '') }}
                  />
                ) : (
                  <td
                    className="border-b border-r px-3 py-2.5 align-top whitespace-pre-wrap text-muted-foreground"
                    data-testid={`source-${cellName}`}
                  >
                    {stripHtml(field.source ?? '')}
                  </td>
                )}
                <td
                  className={cn(
                    'relative border-b p-0 align-top',
                    'focus-within:z-10 focus-within:ring-1 focus-within:ring-ring focus-within:ring-inset',
                  )}
                >
                  {field.type === 'html' ? (
                    <RichTextEditor
                      ariaLabel={`${cellName} ${locale}`}
                      className="rounded-none border-0 bg-transparent shadow-none focus-within:border-0 focus-within:shadow-none [&_.tiptap]:min-h-20"
                      value={cellValue(row, field.key)}
                      disabled={saving}
                      onChange={(next: string) => handleChange(row, field, next)}
                    />
                  ) : (
                    <Textarea
                      aria-label={`${cellName} ${locale}`}
                      rows={1}
                      className="min-h-0 resize-none rounded-none border-0 bg-transparent px-3 py-2.5 shadow-none focus:border-transparent focus:shadow-none focus-visible:ring-0"
                      value={cellValue(row, field.key)}
                      disabled={saving}
                      onChange={(e) => handleChange(row, field, e.target.value)}
                    />
                  )}
                </td>
              </tr>
            )
          }),
        )}
      </tbody>
    </table>
  )
}

/** Flattens the matrix tree (root + nested children) into ordered rows.
 *  A child's left-column label is the label the server names it by, or its
 *  own source value (e.g. "Small"), so the grid reads as a hierarchy; the
 *  root's rows use the field i18n labels. */
function flattenTree(data: ResourceTranslations, fields?: readonly string[]): TranslationRow[] {
  const rows: TranslationRow[] = []

  const pushNode = (node: ResourceTranslations | ResourceTranslationsNode, indent: number) => {
    rows.push({
      resourceType: node.resource_type,
      resourceId: node.resource_id,
      indent,
      fields:
        indent === 0 && fields ? node.fields.filter((f) => fields.includes(f.key)) : node.fields,
      translations: node.translations,
      // Children typically have a single field; label the row by its source so
      // the hierarchy reads naturally ("Size" → "Small", "Medium"). A custom
      // field's value is named by its field instead ("Care instructions").
      rowLabel:
        indent > 0 ? (node.fields[0]?.label ?? node.fields[0]?.source ?? undefined) : undefined,
    })
    for (const child of node.children ?? []) pushNode(child, indent + 1)
  }

  pushNode(data, 0)
  return rows
}

// A rich-text source is shown as the formatted text the translator's editor
// next to it holds — paragraphs, lists, bold, links — not as plain text.
const SOURCE_PROSE = [
  'min-w-0 break-words [&>:first-child]:mt-0 [&>:last-child]:mb-0',
  '[&_p]:my-2 [&_h1]:my-2 [&_h2]:my-2 [&_h3]:my-2 [&_h4]:my-2 [&_h5]:my-2 [&_h6]:my-2',
  '[&_h1]:font-semibold [&_h2]:font-semibold [&_h3]:font-semibold [&_h4]:font-semibold',
  '[&_ul]:my-2 [&_ul]:list-disc [&_ul]:ps-5 [&_ol]:my-2 [&_ol]:list-decimal [&_ol]:ps-5',
  '[&_blockquote]:my-2 [&_blockquote]:border-s-2 [&_blockquote]:ps-3',
  '[&_a]:text-link [&_a]:underline [&_a]:underline-offset-2',
  '[&_img]:h-auto [&_img]:max-w-full',
  '[&_pre]:my-2 [&_pre]:overflow-x-auto [&_pre]:whitespace-pre [&_pre]:font-mono [&_pre]:text-xs',
].join(' ')

// Sample data and CSV imports can store a description as bare text, with line
// breaks and at most an inline tag or two. Only a source laid out with block
// markup is shown as HTML; any other keeps its line breaks as plain text.
const BLOCK_MARKUP = /<(p|br|hr|h[1-6]|ul|ol|li|blockquote|pre)[\s/>]/i

function isRichSource(field: TranslatableField): boolean {
  return field.type === 'html' && BLOCK_MARKUP.test(field.source ?? '')
}

let sourcePurifier: ReturnType<typeof DOMPurify> | undefined

// The tags and attributes the rich-text editor writes, the same list as
// Spree::RichTextSanitizer's defaults. Anything else (an svg, a video, a form)
// is dropped, keeping its text.
const SOURCE_TAGS = [
  'p',
  'br',
  'hr',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'strong',
  'em',
  's',
  'u',
  'code',
  'pre',
  'blockquote',
  'ul',
  'ol',
  'li',
  'a',
  'img',
]
const SOURCE_ATTRIBUTES = ['href', 'target', 'rel', 'title', 'src', 'alt', 'width', 'height']

// The source is the store's own description, but it is still sanitized: a
// write that skips the model's sanitizer can store any HTML, and nothing in it
// may run script in the dashboard. Links open in a new tab so following one
// keeps the editor.
function sanitizeSource(html: string): string {
  if (!sourcePurifier) {
    sourcePurifier = DOMPurify(window)
    sourcePurifier.addHook('afterSanitizeAttributes', (node) => {
      if (node.tagName === 'A') {
        node.setAttribute('target', '_blank')
        node.setAttribute('rel', 'noopener noreferrer')
      }
    })
  }
  return sourcePurifier.sanitize(html, {
    ALLOWED_TAGS: SOURCE_TAGS,
    ALLOWED_ATTR: SOURCE_ATTRIBUTES,
  })
}

// Plain text of an HTML fragment, keeping paragraph and line breaks so the
// read-only "Original" column mirrors the structure translators are working on.
// DOMParser handles nested/malformed tags correctly — a single-pass regex strip
// can leak tags via patterns like `<scr<script>ipt>`
// (CodeQL js/incomplete-multi-character-sanitization).
const BLOCK_SELECTOR = 'p, div, li, ul, ol, blockquote, pre, h1, h2, h3, h4, h5, h6, tr'

function stripHtml(html: string): string {
  const doc = new DOMParser().parseFromString(html, 'text/html')
  // Drop indentation-only text nodes at block boundaries — the cell renders with
  // `whitespace-pre-wrap`, so they would show up as leading spaces. Whitespace
  // between inline elements (`<b>a</b> <i>b</i>`) and inside `<pre>` is kept.
  const walker = doc.createTreeWalker(doc.body, NodeFilter.SHOW_TEXT)
  const blankNodes: Node[] = []
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    if (node.textContent?.trim() !== '' || node.parentElement?.closest('pre')) continue
    const isBlock = (n: Node | null) => n instanceof Element && n.matches(BLOCK_SELECTOR)
    const atBlockEdge = isBlock(node.parentElement) && (!node.previousSibling || !node.nextSibling)
    if (atBlockEdge || isBlock(node.previousSibling) || isBlock(node.nextSibling)) {
      blankNodes.push(node)
    }
  }
  for (const node of blankNodes) node.parentNode?.removeChild(node)

  for (const br of Array.from(doc.body.querySelectorAll('br'))) {
    br.replaceWith(doc.createTextNode('\n'))
  }
  for (const block of Array.from(doc.body.querySelectorAll(BLOCK_SELECTOR))) {
    if (block.tagName === 'LI') {
      block.append(doc.createTextNode('\n'))
    } else if (
      !(block.tagName === 'P' && block.parentElement?.tagName === 'LI' && !block.nextElementSibling)
    ) {
      block.append(doc.createTextNode('\n\n'))
    }
  }
  return (doc.body.textContent ?? '').replace(/\n{3,}/g, '\n\n').trim()
}
