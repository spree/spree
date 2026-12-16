import { Button } from '@spree/dashboard-ui'
import { LanguagesIcon } from '@spree/dashboard-ui/icons'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import type { TranslatableResourceType } from '../../../hooks/use-translations'
import { ResourceTranslationsDialog } from './resource-translations-dialog'

interface ManageTranslationsButtonProps {
  /** Public resource token, e.g. `option_type`, `custom_field_definition`. */
  resourceType: TranslatableResourceType
  /** Prefixed id of the record being translated. */
  resourceId: string
}

/**
 * Opens the translations editor for a record from the header of its edit
 * sheet. The editor is mounted only once opened, so editing the record does
 * not fetch its translations.
 */
export function ManageTranslationsButton({
  resourceType,
  resourceId,
}: ManageTranslationsButtonProps) {
  const { t } = useTranslation()
  const [open, setOpen] = useState(false)

  return (
    <>
      <Button type="button" size="sm" variant="outline" onClick={() => setOpen(true)}>
        <LanguagesIcon className="size-4" />
        {t('admin.translations.manage')}
      </Button>
      {open && (
        <ResourceTranslationsDialog
          resourceType={resourceType}
          resourceId={resourceId}
          open={open}
          onOpenChange={setOpen}
        />
      )}
    </>
  )
}
