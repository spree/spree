import type { LineItem } from '@spree/admin-sdk'
import {
  isBlankCustomFieldValue,
  LineItemCustomFields,
  Subject,
  useCustomFieldDefinitions,
  usePermissions,
  useStore,
} from '@spree/dashboard-core'
import {
  Button,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
} from '@spree/dashboard-ui'
import { PencilIcon } from '@spree/dashboard-ui/icons'
import { useCallback, useMemo, useRef, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { useUpdateLineItemCustomFields } from '../../../hooks/use-order'
import {
  type CustomFieldsDraft,
  CustomFieldsInlineCard,
  DraftCustomFieldsProvider,
  rejectInvalidValues,
  valuesByDefinitionId,
  valuesEqual,
} from '../custom-fields/custom-fields-inline'

/**
 * What was written on one order line, under the line, with an action for
 * staff to correct it. Renders nothing for a line with no values.
 */
export function OrderLineItemCustomFields({
  orderId,
  lineItem,
}: {
  orderId: string
  lineItem: LineItem
}) {
  const { t } = useTranslation()
  const { timezone } = useStore()
  const { permissions } = usePermissions()
  const [open, setOpen] = useState(false)
  const fields = lineItem.custom_fields ?? []
  // A line with no values yet still gets the edit action while the store has
  // fields to fill in, so staff can add a missing answer or restore one.
  const { data: definitionsResponse } = useCustomFieldDefinitions('line_item')
  const canAdd = (definitionsResponse?.data ?? []).length > 0

  if (fields.length === 0 && !canAdd) return null

  return (
    <div className="flex items-start gap-2">
      <LineItemCustomFields fields={fields} timezone={timezone} />
      {permissions.can('update', Subject.Order) && (
        <Button
          type="button"
          variant="ghost"
          size="icon-xs"
          onClick={() => setOpen(true)}
          aria-label={t('admin.orders.detail.line_item_fields.edit', { name: lineItem.name })}
        >
          <PencilIcon className="size-3.5" />
        </Button>
      )}
      {open && (
        <LineItemCustomFieldsSheet
          orderId={orderId}
          lineItem={lineItem}
          open={open}
          onOpenChange={setOpen}
        />
      )}
    </div>
  )
}

function LineItemCustomFieldsSheet({
  orderId,
  lineItem,
  open,
  onOpenChange,
}: {
  orderId: string
  lineItem: LineItem
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const draft = useLineItemCustomFieldsDraft(orderId, lineItem)
  const [saving, setSaving] = useState(false)

  async function save() {
    setSaving(true)
    try {
      if (await draft.save()) onOpenChange(false)
    } finally {
      setSaving(false)
    }
  }

  return (
    <Sheet open={open} onOpenChange={(next) => onOpenChange(next as boolean)}>
      <SheetContent side="right">
        <SheetHeader>
          <SheetTitle>{t('admin.orders.detail.line_item_fields.title')}</SheetTitle>
          <SheetDescription>{lineItem.name}</SheetDescription>
        </SheetHeader>
        <div className="flex-1 overflow-y-auto p-4">
          <DraftCustomFieldsProvider draft={draft}>
            <CustomFieldsInlineCard hideWhenEmpty />
          </DraftCustomFieldsProvider>
        </div>
        <SheetFooter>
          <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
            {t('admin.actions.cancel')}
          </Button>
          <Button type="button" onClick={save} disabled={saving || !draft.isDirty}>
            {t('admin.actions.save')}
          </Button>
        </SheetFooter>
      </SheetContent>
    </Sheet>
  )
}

/**
 * The line's values as a draft the shared custom field editor reads. A line
 * has no `custom_fields` endpoint of its own, so changes are saved together
 * through the item update.
 */
function useLineItemCustomFieldsDraft(orderId: string, lineItem: LineItem): CustomFieldsDraft {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const { data: definitionsResponse, isLoading, isError } = useCustomFieldDefinitions('line_item')
  const update = useUpdateLineItemCustomFields(orderId, lineItem.id)
  const definitions = useMemo(() => definitionsResponse?.data ?? [], [definitionsResponse?.data])
  const [drafts, setDrafts] = useState<Record<string, unknown>>({})

  const saved = useMemo(
    () => valuesByDefinitionId(lineItem.custom_fields),
    [lineItem.custom_fields],
  )

  const changed = useMemo(
    () =>
      Object.entries(drafts).filter(
        ([id, value]) => !valuesEqual(value ?? null, saved[id] ?? null),
      ),
    [drafts, saved],
  )

  // The latest drafts, read once a save returns, to see whether staff kept typing.
  const draftsRef = useRef(drafts)
  draftsRef.current = drafts

  const setValue = useCallback((definitionId: string, value: unknown) => {
    setDrafts((previous) => ({ ...previous, [definitionId]: value }))
  }, [])

  const reset = useCallback(() => setDrafts({}), [])

  const save = useCallback(async () => {
    if (changed.length === 0) return true
    // Staff rules: each changed value meets its field's rules; `required` stays advisory.
    const changedIds = new Set(changed.map(([id]) => id))
    const values = { ...saved, ...drafts }
    if (
      rejectInvalidValues(
        definitions,
        values,
        (def) => changedIds.has(def.id),
        () => false,
        t,
      )
    )
      return false
    try {
      await update.mutateAsync(
        changed.map(([id, value]) => ({
          custom_field_definition_id: id,
          value: isBlankCustomFieldValue(value) ? '' : value,
        })),
      )
      // Only the values this save sent: an edit made while it ran stays, and
      // the sheet stays open for it.
      // Drafts that match what is now stored (the values sent, over the saved
      // ones) are not unsaved changes either.
      const stored: Record<string, unknown> = { ...saved, ...Object.fromEntries(changed) }
      const remaining = { ...draftsRef.current }
      for (const [id, value] of Object.entries(remaining))
        if (valuesEqual(value ?? null, stored[id] ?? null)) delete remaining[id]
      setDrafts(remaining)
      return Object.keys(remaining).length === 0
    } catch {
      // The mutation toasts the refusal; the edits stay for a retry.
      return false
    }
  }, [changed, definitions, drafts, saved, t, update])

  return useMemo(
    () => ({
      ownerType: 'line_item',
      resourceType: 'line_item',
      definitions,
      isLoading,
      canEdit: permissions.can('update', Subject.Order),
      loadFailed: isError,
      values: { ...saved, ...drafts },
      setValue,
      isDirty: changed.length > 0,
      showRequiredErrors: false,
      reset,
      save,
    }),
    [definitions, isLoading, isError, permissions, saved, drafts, setValue, changed, reset, save],
  )
}
