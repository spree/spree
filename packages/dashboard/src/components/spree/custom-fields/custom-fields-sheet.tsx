import type { CustomFieldOwnerType } from '@spree/admin-sdk'
import { useCustomFieldDefinitions, usePermissions } from '@spree/dashboard-core'
import {
  DropdownMenuItem,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetHeader,
  SheetTitle,
} from '@spree/dashboard-ui'
import { ListChecksIcon } from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { ApiCustomFieldsCard } from './custom-fields-inline'

/**
 * Custom fields for the rows of a list whose records have no page or sheet of
 * their own: an order's fulfillments, returns, exchanges and claims, and an
 * option type's values. Call it once beside the list, give each row a
 * `CustomFieldsMenuItem` (or call `show`), and render `sheet` once.
 *
 * `available` stays false until the store defines a field for the type and
 * for staff who cannot edit the record, so a store that uses none sees no
 * extra menu item. Pass `enabled: false` while the list is empty, so a page
 * without such records asks the server nothing.
 */
export function useCustomFieldsSheet(
  ownerType: CustomFieldOwnerType,
  { enabled = true }: { enabled?: boolean } = {},
) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const canEdit = enabled && permissions.can('update', ownerType)
  const { data: definitions } = useCustomFieldDefinitions(canEdit ? ownerType : '')
  const [viewing, setViewing] = useState<{ id: string; name?: string }>()
  const [open, setOpen] = useState(false)

  return {
    available: canEdit && (definitions?.data.length ?? 0) > 0,
    show(id: string, name?: string) {
      setViewing({ id, name })
      setOpen(true)
    },
    sheet: (
      <Sheet open={open} onOpenChange={setOpen}>
        <SheetContent>
          <SheetHeader>
            <SheetTitle>{t('admin.components.custom_fields.section_title')}</SheetTitle>
            {viewing?.name && <SheetDescription>{viewing.name}</SheetDescription>}
          </SheetHeader>
          <div className="flex min-h-0 flex-1 flex-col gap-6 overflow-y-auto p-4">
            {viewing && <ApiCustomFieldsCard ownerType={ownerType} ownerId={viewing.id} />}
          </div>
        </SheetContent>
      </Sheet>
    ),
  }
}

export type CustomFieldsSheet = ReturnType<typeof useCustomFieldsSheet>

/** Renders nothing while the sheet is not available, so a menu needs no check of its own. */
export function CustomFieldsMenuItem({
  sheet,
  id,
  name,
}: {
  sheet: CustomFieldsSheet
  id: string
  name?: string
}) {
  const { t } = useTranslation()
  if (!sheet.available) return null

  return (
    <DropdownMenuItem onClick={() => sheet.show(id, name)}>
      <ListChecksIcon className="size-4" />
      {t('admin.components.custom_fields.section_title')}
    </DropdownMenuItem>
  )
}
