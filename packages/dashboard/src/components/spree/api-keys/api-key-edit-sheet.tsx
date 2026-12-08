import { zodResolver } from '@hookform/resolvers/zod'
import { type ApiKey, SpreeError } from '@spree/admin-sdk'
import { mapSpreeErrorsToForm } from '@spree/dashboard-core'
import {
  Button,
  Field,
  FieldLabel,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  toastManager,
} from '@spree/dashboard-ui'
import { Controller, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import { useUpdateApiKey } from '../../../hooks/use-api-keys'
import { useOnSheetOpen } from '../../../hooks/use-on-sheet-open'
import { ApiKeyNameField, FormErrorBanner, ServerSideCheckbox } from './api-key-form-fields'
import { ScopePicker } from './api-key-scope-picker'

type EditFormValues = { name: string; server_side: boolean }

// Lifted dialog (one instance per page, driven by `apiKey`) — mirrors
// TokenRevealDialog. The name is editable, and a publishable key can be made
// server-side or not; secret keys show their scopes disabled since scopes are
// fixed for the life of a key.
export function EditApiKeyDialog({
  apiKey,
  onOpenChange,
}: {
  apiKey: ApiKey | null
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const updateMutation = useUpdateApiKey()

  const form = useForm<EditFormValues>({
    resolver: zodResolver(
      z.object({
        name: z.string().min(1, t('admin.fields.api_key.name.required')),
        server_side: z.boolean(),
      }),
    ),
    defaultValues: { name: '', server_side: false },
  })

  // Re-sync the form every time the sheet opens. `defaultValues` alone won't
  // update across opens (the sheet is mounted once and reused), and keying on
  // the key object would skip a re-open of the same cached row, leaving the
  // previous unsaved name in the field.
  useOnSheetOpen(!!apiKey, () => {
    if (apiKey) form.reset({ name: apiKey.name, server_side: apiKey.server_side })
  })

  async function onSubmit(values: EditFormValues) {
    if (!apiKey) return
    try {
      await updateMutation.mutateAsync({
        id: apiKey.id,
        params: {
          name: values.name,
          // Sent only when ticked or unticked here, so saving a new name can't
          // undo a change someone else made since this sheet opened.
          server_side: form.formState.dirtyFields.server_side ? values.server_side : undefined,
        },
      })
      toastManager.add({ type: 'success', title: t('admin.messages.key_updated') })
      onOpenChange(false)
    } catch (err) {
      if (mapSpreeErrorsToForm(err, form.setError)) return
      if (err instanceof SpreeError) throw err
      toastManager.add({
        type: 'error',
        title: err instanceof Error ? err.message : t('admin.api_keys.errors.failed_to_update'),
      })
    }
  }

  return (
    <Sheet open={!!apiKey} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t('admin.api_keys.edit_sheet_title')}</SheetTitle>
          <SheetDescription>{t('admin.api_keys.edit_sheet_description')}</SheetDescription>
        </SheetHeader>
        <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            <FormErrorBanner message={form.formState.errors.root?.message} />
            <ApiKeyNameField
              id="edit-api-key-name"
              register={form.register}
              error={form.formState.errors.name}
            />

            {apiKey?.key_type === 'publishable' && (
              <Controller
                name="server_side"
                control={form.control}
                render={({ field }) => (
                  <ServerSideCheckbox
                    id="edit-api-key-server-side"
                    checked={field.value}
                    onCheckedChange={field.onChange}
                  />
                )}
              />
            )}

            {apiKey?.key_type === 'secret' && apiKey.scopes.length > 0 && (
              <Field>
                <FieldLabel>{t('admin.fields.api_key.scopes.label')}</FieldLabel>
                {/* Scopes are fixed for the life of a key — rendered disabled.
                    To change authority, create a new key and revoke this one. */}
                <ScopePicker value={apiKey.scopes} disabled />
                <p className="text-xs text-muted-foreground">
                  {t('admin.api_keys.scopes_immutable_help')}
                </p>
              </Field>
            )}
          </div>
          <SheetFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => onOpenChange(false)}
              disabled={form.formState.isSubmitting}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={form.formState.isSubmitting}>
              {form.formState.isSubmitting ? t('admin.actions.saving') : t('admin.actions.save')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}
