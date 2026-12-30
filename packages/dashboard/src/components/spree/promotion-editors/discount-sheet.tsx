import { Slot } from '@spree/dashboard-core'
import { Sheet, SheetContent, SheetDescription, SheetHeader, SheetTitle } from '@spree/dashboard-ui'
import { useState } from 'react'
import { useTranslation } from 'react-i18next'
import { missingFromOffer } from '../../../lib/promotion-offer'
import { DiscountPicker, DiscountSettings, useHasOwnEditor } from './discount-fields'
import { EditorShell } from './editor-shell'
import { actionFormSlot, type PromotionActionFormDraft } from './types'

/** Adds a further discount, or edits one of several, with the choices the form itself has. */
export function DiscountSheet({
  draft,
  isNew,
  onSave,
  onClose,
}: {
  draft: PromotionActionFormDraft
  isNew: boolean
  onSave: (next: PromotionActionFormDraft) => void
  onClose: () => void
}) {
  const { t } = useTranslation()
  const [action, setAction] = useState(draft)
  const [submitted, setSubmitted] = useState(false)
  const hasOwnEditor = useHasOwnEditor(action.type)
  const missing = submitted ? missingFromOffer(action) : null

  function save() {
    setSubmitted(true)
    if (missingFromOffer(action)) return
    onSave(action)
    onClose()
  }

  return (
    <Sheet open onOpenChange={(open) => !open && onClose()}>
      <SheetContent className="sm:max-w-xl">
        <SheetHeader>
          <SheetTitle>
            {t(
              isNew
                ? 'admin.promotions.actions_card.add_action'
                : 'admin.promotions.action_edit.title',
            )}
          </SheetTitle>
          <SheetDescription>{t('admin.promotions.action_edit.description')}</SheetDescription>
        </SheetHeader>
        {hasOwnEditor ? (
          <>
            <div className="max-h-1/2 shrink-0 overflow-y-auto p-4">
              <DiscountPicker action={action} onChange={setAction} />
            </div>
            <Slot
              // Another calculator is a new draft to the editor, though the row stays the same.
              key={`${action._localId}-${action.calculator?.type}`}
              name={actionFormSlot(action.type)}
              context={{ draft: action, onSave, onClose }}
            />
          </>
        ) : (
          <EditorShell
            onSave={save}
            onCancel={onClose}
            pending={false}
            saveLabel={isNew ? t('admin.actions.add') : undefined}
          >
            <DiscountPicker action={action} onChange={setAction} />
            <DiscountSettings
              action={action}
              error={
                missing
                  ? { message: t(`admin.promotions.validation.offer_${missing}_required`) }
                  : undefined
              }
              onChange={setAction}
            />
          </EditorShell>
        )}
      </SheetContent>
    </Sheet>
  )
}
