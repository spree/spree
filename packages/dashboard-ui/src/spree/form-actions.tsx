import { useHotkey } from '@tanstack/react-hotkeys'
import { useEffect } from 'react'
import { type FieldValues, type UseFormReturn, useFormState } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { StatusDot } from '../ui/badge'
import { Button } from '../ui/button'
import { Loader2Icon } from './icons'
import { StableLabel } from './stable-label'

/**
 * Submit button wired to a `react-hook-form` instance. Always rendered,
 * disabled until the form is dirty. Replaces the legacy "footer pops up
 * when something changes" pattern with an always-visible header.
 *
 * Reads `isDirty` and `isSubmitting` from the RHF form state via
 * `useFormState`, so the button re-renders independently of the parent page
 * and won't churn on every keystroke.
 *
 * Uses `<button type="submit">` and relies on the surrounding `<form>` to
 * dispatch submission — same flow as the legacy sticky footer. ⌘S keyboard
 * submission is handled separately by `useFormSubmitShortcut`.
 */
export function FormSaveButton<TFieldValues extends FieldValues>({
  form,
  label,
  savingLabel,
  dirty = false,
  disabled = false,
}: {
  form: UseFormReturn<TFieldValues, any, any>
  label?: string
  savingLabel?: string
  /**
   * Unsaved changes held outside the form — custom field drafts the page
   * saves from its own submit — counted as dirty alongside the form's own.
   */
  dirty?: boolean
  /** Holds Save back for a reason the form state cannot see, such as an upload in flight. */
  disabled?: boolean
}) {
  const { t } = useTranslation()
  const { isDirty, isSubmitting } = useFormState({ control: form.control })
  const idle = <span>{label ?? t('admin.actions.save')}</span>
  const savingText = <span>{savingLabel ?? t('admin.actions.saving')}</span>

  return (
    <Button type="submit" disabled={!(isDirty || dirty) || isSubmitting || disabled}>
      {/* Sized to the wider of the two states, so the header's other
          buttons don't move while it saves. The hidden copy's spinner stays
          still, so it doesn't animate unseen for as long as the form is open. */}
      <StableLabel
        reserve={[
          <>
            <Loader2Icon />
            {savingText}
          </>,
          idle,
        ]}
      >
        {isSubmitting ? (
          <>
            <Loader2Icon className="animate-spin" />
            {savingText}
          </>
        ) : (
          idle
        )}
      </StableLabel>
    </Button>
  )
}

/**
 * Discard button wired to a `react-hook-form` instance. Renders only when
 * the form is dirty (so the header stays uncluttered for read-only pages).
 *
 * Calls `form.reset()` by default — pass `onDiscard` to override (e.g., to
 * reset to a freshly-fetched server value rather than the original mount
 * defaults).
 */
export function FormDiscardButton<TFieldValues extends FieldValues>({
  form,
  label,
  onDiscard,
  dirty = false,
}: {
  form: UseFormReturn<TFieldValues, any, any>
  label?: string
  onDiscard?: () => void
  /**
   * Unsaved changes held outside the form — custom field drafts the page
   * saves from its own submit — counted as dirty alongside the form's own.
   * Pass `onDiscard` too, so discarding drops them.
   */
  dirty?: boolean
}) {
  const { t } = useTranslation()
  const { isDirty, isSubmitting } = useFormState({ control: form.control })

  if (!isDirty && !dirty) return null

  return (
    <>
      {/* Says why Save just woke up, so a change made far down a long form is
          not missed in the sticky header. Hidden on phones, where the header
          has no room for it. */}
      <span className="hidden items-center gap-1.5 text-base text-muted-foreground sm:inline-flex">
        <StatusDot status="pending" />
        {t('admin.common.unsaved_label')}
      </span>
      <Button
        type="button"
        variant="outline"
        disabled={isSubmitting}
        onClick={onDiscard ?? (() => form.reset())}
      >
        {label ?? t('admin.actions.discard')}
      </Button>
    </>
  )
}

/**
 * Convenience: render Discard + Save side-by-side. Most pages just want both.
 */
export function FormActions<TFieldValues extends FieldValues>({
  form,
  saveLabel,
  savingLabel,
  discardLabel,
  onDiscard,
  dirty,
  disabled,
}: {
  form: UseFormReturn<TFieldValues, any, any>
  saveLabel?: string
  savingLabel?: string
  discardLabel?: string
  onDiscard?: () => void
  /** Holds Save back, as on `FormSaveButton`. */
  disabled?: boolean
  /**
   * Unsaved changes held outside the form — custom field drafts the page
   * saves from its own submit — counted as dirty alongside the form's own.
   */
  dirty?: boolean
}) {
  return (
    <>
      <FormDiscardButton form={form} label={discardLabel} onDiscard={onDiscard} dirty={dirty} />
      <FormSaveButton
        form={form}
        label={saveLabel}
        savingLabel={savingLabel}
        dirty={dirty}
        disabled={disabled}
      />
    </>
  )
}

/**
 * Bind ⌘S / Ctrl+S to submit a `react-hook-form` instance. Mount once per
 * form. Skips when the form is pristine or already submitting — same gate
 * as the visual Save button. Schema validation still runs inside
 * `form.handleSubmit`, so invalid input rejects on its own without us
 * needing to read `isValid` (which is unreliable under the default
 * `onSubmit` validation mode).
 *
 * Also wires `beforeunload` to warn if the user closes the tab or navigates
 * away while the form is dirty. (TanStack Router internal navigation is not
 * intercepted — the SPA's own dirty-route guard would belong elsewhere.)
 */
export function useFormSubmitShortcut<TFieldValues extends FieldValues>(
  form: UseFormReturn<TFieldValues, any, any>,
  onSubmit: (values: TFieldValues) => void | Promise<void>,
  /** Unsaved changes held outside the form, as on `FormActions`. */
  { dirty: externalDirty = false }: { dirty?: boolean } = {},
) {
  const { isDirty: formDirty, isSubmitting } = useFormState({ control: form.control })
  const isDirty = formDirty || externalDirty

  useHotkey(
    'Mod+S',
    () => {
      if (!isDirty || isSubmitting) return
      void form.handleSubmit(onSubmit)()
    },
    // Mod+S targets a form-level action, so it should fire even while focus
    // is inside an input. Default for Mod-combos already does this; pinned
    // here to be explicit and survive future library default changes.
    { ignoreInputs: false },
  )

  useEffect(() => {
    if (!isDirty) return
    const handler = (event: BeforeUnloadEvent) => {
      event.preventDefault()
    }
    window.addEventListener('beforeunload', handler)
    return () => window.removeEventListener('beforeunload', handler)
  }, [isDirty])
}
