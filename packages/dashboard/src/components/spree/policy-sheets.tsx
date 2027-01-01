import { zodResolver } from '@hookform/resolvers/zod'
import type { PolicyCreateParams } from '@spree/admin-sdk'
import {
  extensionFormValues,
  extensionSubmitValues,
  HostFormSlot,
  mapSpreeErrorsToForm,
} from '@spree/dashboard-core'
import {
  Button,
  Field,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
} from '@spree/dashboard-ui'
import { useEffect } from 'react'
import { Controller, type UseFormReturn, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { useCreatePolicy, usePolicy, useUpdatePolicy } from '../../hooks/use-policies'
import {
  POLICY_DEFAULTS,
  type PolicyFormValues,
  policyFormSchema,
  policyToFormValues,
  policyValuesToParams,
} from '../../schemas/policy'
import { MediaRichTextEditor } from './media-rich-text-editor'
import { policyHintKey } from './policy-hint'

// A legal document needs more room than the default sheet gives a short form.
const POLICY_SHEET_WIDTH = 'data-[side=right]:max-w-[860px]'

export function CreatePolicySheet({
  open,
  onOpenChange,
}: {
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const createMutation = useCreatePolicy()
  const form = useForm<PolicyFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(policyFormSchema) as any,
    defaultValues: { ...POLICY_DEFAULTS, ...extensionFormValues('policy', null) },
  })

  async function onSubmit(values: PolicyFormValues) {
    try {
      await createMutation.mutateAsync({
        ...(policyValuesToParams(values) as PolicyCreateParams),
        ...extensionSubmitValues('policy', form),
      })
      form.reset(POLICY_DEFAULTS)
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet
      open={open}
      onOpenChange={(next) => {
        if (!next) form.reset(POLICY_DEFAULTS)
        onOpenChange(next)
      }}
    >
      <SheetContent className={POLICY_SHEET_WIDTH}>
        <SheetHeader>
          <SheetTitle>{t('admin.pages.settings.policies.add_sheet_title')}</SheetTitle>
          <SheetDescription>{t('admin.policies.create_description')}</SheetDescription>
        </SheetHeader>
        <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            <PolicyFormFields form={form} />
            <HostFormSlot
              form={form}
              name="policy.form_fields"
              context={{ policy: undefined, mode: 'new' }}
            />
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
              {form.formState.isSubmitting
                ? t('admin.actions.creating')
                : t('admin.policies.create_label')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}

export function EditPolicySheet({
  id,
  open,
  onOpenChange,
}: {
  id: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { data: policy, isLoading } = usePolicy(id)
  const updateMutation = useUpdatePolicy(id)

  const form = useForm<PolicyFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(policyFormSchema) as any,
    defaultValues: POLICY_DEFAULTS,
  })

  useEffect(() => {
    if (policy) {
      form.reset({ ...policyToFormValues(policy), ...extensionFormValues('policy', policy) })
    }
  }, [policy, form])

  async function onSubmit(values: PolicyFormValues) {
    try {
      await updateMutation.mutateAsync({
        ...policyValuesToParams(values),
        ...extensionSubmitValues('policy', form),
      })
      form.reset(values)
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent className={POLICY_SHEET_WIDTH}>
        <SheetHeader>
          <SheetTitle>
            {policy?.name ?? t('admin.pages.settings.policies.edit_sheet_title')}
          </SheetTitle>
          <SheetDescription>{t('admin.policies.edit_description')}</SheetDescription>
        </SheetHeader>
        {isLoading ? (
          <div className="p-4 text-base text-muted-foreground">{t('admin.common.loading')}</div>
        ) : (
          <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
            <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
              <PolicyFormFields form={form} slug={policy?.slug} />
              <HostFormSlot
                form={form}
                name="policy.form_fields"
                context={{ policy, mode: 'edit' }}
              />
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
              <Button
                type="submit"
                disabled={form.formState.isSubmitting || !form.formState.isDirty}
              >
                {form.formState.isSubmitting ? t('admin.actions.saving') : t('admin.actions.save')}
              </Button>
            </SheetFooter>
          </form>
        )}
      </SheetContent>
    </Sheet>
  )
}

function PolicyFormFields({
  form,
  slug,
}: {
  form: UseFormReturn<PolicyFormValues>
  slug?: string
}) {
  const { t } = useTranslation()
  const { errors } = form.formState

  return (
    <FieldGroup>
      {errors.root?.message && (
        <p className="text-base text-destructive" role="alert">
          {errors.root.message}
        </p>
      )}

      <Field>
        <FieldLabel htmlFor="policy-name">{t('admin.fields.name.label')}</FieldLabel>
        <Input
          id="policy-name"
          autoFocus
          placeholder={t('admin.fields.policy.name.placeholder')}
          aria-invalid={!!errors.name || undefined}
          {...form.register('name')}
        />
        <FieldError errors={[errors.name]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="policy-slug">{t('admin.fields.slug.label')}</FieldLabel>
        <Input
          id="policy-slug"
          placeholder={t('admin.fields.policy.slug.placeholder')}
          aria-invalid={!!errors.slug || undefined}
          {...form.register('slug')}
        />
        <p className="text-xs text-muted-foreground">{t('admin.fields.policy.slug.help')}</p>
        <FieldError errors={[errors.slug]} />
      </Field>

      <Field>
        <FieldLabel htmlFor="policy-body">{t('admin.fields.policy.body.label')}</FieldLabel>
        <p className="text-muted-foreground text-xs">{t(policyHintKey(slug))}</p>
        <Controller
          control={form.control}
          name="body"
          render={({ field }) => (
            <MediaRichTextEditor
              id="policy-body"
              ariaLabel={t('admin.fields.policy.body.label')}
              value={field.value}
              onChange={field.onChange}
            />
          )}
        />
        <FieldError errors={[errors.body]} />
      </Field>
    </FieldGroup>
  )
}
