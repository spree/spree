import { zodResolver } from '@hookform/resolvers/zod'
import type { Customer } from '@spree/admin-sdk'
import { mapSpreeErrorsToForm, PersonAvatar, TagCombobox, useStore } from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardAction,
  CardHeader,
  CardSection,
  CardSections,
  CardTitle,
  cn,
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
  Switch,
} from '@spree/dashboard-ui'
import { PencilIcon } from '@spree/dashboard-ui/icons'
import { Link } from '@tanstack/react-router'
import { useState } from 'react'
import { Controller, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { useUpdateCustomer } from '../../../hooks/use-customers'
import { useOnSheetOpen } from '../../../hooks/use-on-sheet-open'
import {
  type CustomerProfileFormValues,
  customerProfileFormSchema,
} from '../../../schemas/customer'
import { EmailLink } from '../email-link'
import { CustomerGroupsSection } from './customer-groups-section'

/** Who the customer is and how the store sorts them: contact details, companies, tags and groups. */
export function CustomerProfileCard({ customer }: { customer: Customer }) {
  const { t } = useTranslation()
  const { storeId } = useStore()
  const [editOpen, setEditOpen] = useState(false)
  const name = customer.anonymized ? '' : customer.full_name.trim()
  const companies = customer.companies ?? []

  return (
    <>
      <Card>
        <CardHeader>
          <CardTitle>{t('admin.pages.customers.detail.section_profile')}</CardTitle>
          <CardAction>
            <Button
              variant="ghost"
              size="icon-sm"
              onClick={() => setEditOpen(true)}
              aria-label={t('admin.actions.edit')}
            >
              <PencilIcon className="size-4" />
            </Button>
          </CardAction>
        </CardHeader>
        <CardSections>
          <CardSection>
            <div className="flex items-center gap-3">
              <PersonAvatar
                size="lg"
                name={name}
                email={customer.anonymized ? undefined : customer.email}
              />
              <div className="flex min-w-0 flex-col">
                {name && <span className="truncate font-medium">{name}</span>}
                <EmailLink
                  email={customer.email}
                  anonymized={customer.anonymized}
                  className={cn('break-words', customer.anonymized && 'text-muted-foreground')}
                />
                {customer.phone && <span>{customer.phone}</span>}
              </div>
            </div>
            <Badge
              variant={customer.accepts_email_marketing ? 'success' : 'secondary'}
              className="mt-2 self-start"
            >
              {customer.accepts_email_marketing
                ? t('admin.customers.detail.subscribed_to_marketing')
                : t('admin.customers.detail.not_subscribed_to_marketing')}
            </Badge>
          </CardSection>

          {companies.length > 0 && (
            <CardSection title={t('admin.customers.columns.companies')}>
              {companies.map((company) => (
                <Link
                  key={company.id}
                  to={'/$storeId/companies/$companyId' as string}
                  params={{ storeId, companyId: company.id }}
                  className="link self-start"
                >
                  {company.name}
                </Link>
              ))}
            </CardSection>
          )}

          {customer.tags?.length > 0 && (
            <CardSection title={t('admin.pages.customers.detail.section_tags')}>
              <div className="flex flex-wrap gap-1.5 pt-1">
                {customer.tags.map((tag) => (
                  <Badge key={tag} variant="secondary">
                    {tag}
                  </Badge>
                ))}
              </div>
            </CardSection>
          )}

          <CustomerGroupsSection customer={customer} />
        </CardSections>
      </Card>
      <EditProfileSheet customer={customer} open={editOpen} onOpenChange={setEditOpen} />
    </>
  )
}

function EditProfileSheet({
  customer,
  open,
  onOpenChange,
}: {
  customer: Customer
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const form = useForm<CustomerProfileFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(customerProfileFormSchema) as any,
    defaultValues: {
      email: customer.email,
      first_name: customer.first_name ?? '',
      last_name: customer.last_name ?? '',
      phone: customer.phone ?? '',
      tags: customer.tags ?? [],
      accepts_email_marketing: customer.accepts_email_marketing,
    },
  })
  const { errors } = form.formState
  const mutation = useUpdateCustomer(customer.id)

  // Re-seed from the latest server values each time the sheet opens, so stale
  // edits from a previous session are discarded.
  useOnSheetOpen(open, () => {
    form.reset({
      email: customer.email,
      first_name: customer.first_name ?? '',
      last_name: customer.last_name ?? '',
      phone: customer.phone ?? '',
      tags: customer.tags ?? [],
      accepts_email_marketing: customer.accepts_email_marketing,
    })
  })

  async function onSubmit(values: CustomerProfileFormValues) {
    try {
      await mutation.mutateAsync(values)
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t('admin.pages.customers.edit_sheet_title')}</SheetTitle>
          <SheetDescription>
            {t('admin.customers.detail.edit_profile_description')}
          </SheetDescription>
        </SheetHeader>
        <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-5">
            {errors.root?.message && (
              <p className="text-base text-destructive" role="alert">
                {errors.root.message}
              </p>
            )}
            <FieldGroup>
              <Field>
                <FieldLabel htmlFor="email">{t('admin.fields.email.label')}</FieldLabel>
                <Input
                  id="email"
                  type="email"
                  aria-invalid={!!errors.email || undefined}
                  {...form.register('email')}
                />
                <FieldError errors={[errors.email]} />
              </Field>
              <Field>
                <FieldLabel htmlFor="first_name">{t('admin.fields.first_name.label')}</FieldLabel>
                <Input
                  id="first_name"
                  aria-invalid={!!errors.first_name || undefined}
                  {...form.register('first_name')}
                />
                <FieldError errors={[errors.first_name]} />
              </Field>
              <Field>
                <FieldLabel htmlFor="last_name">{t('admin.fields.last_name.label')}</FieldLabel>
                <Input
                  id="last_name"
                  aria-invalid={!!errors.last_name || undefined}
                  {...form.register('last_name')}
                />
                <FieldError errors={[errors.last_name]} />
              </Field>
              <Field>
                <FieldLabel htmlFor="phone">{t('admin.fields.phone.label')}</FieldLabel>
                <Input
                  id="phone"
                  aria-invalid={!!errors.phone || undefined}
                  {...form.register('phone')}
                />
                <FieldError errors={[errors.phone]} />
              </Field>
              <Field>
                <FieldLabel>{t('admin.fields.customer.tags.label')}</FieldLabel>
                <Controller
                  name="tags"
                  control={form.control}
                  render={({ field }) => (
                    <TagCombobox
                      taggableType="customer"
                      value={field.value}
                      onChange={field.onChange}
                    />
                  )}
                />
              </Field>
              <Field>
                <div className="flex items-start justify-between gap-4">
                  <FieldLabel htmlFor="accepts_email_marketing" className="cursor-pointer">
                    {t('admin.fields.customer.accepts_email_marketing.label')}
                  </FieldLabel>
                  <Controller
                    name="accepts_email_marketing"
                    control={form.control}
                    render={({ field }) => (
                      <Switch
                        id="accepts_email_marketing"
                        checked={!!field.value}
                        onCheckedChange={field.onChange}
                      />
                    )}
                  />
                </div>
              </Field>
            </FieldGroup>
          </div>
          <SheetFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => onOpenChange(false)}
              disabled={mutation.isPending}
            >
              {t('admin.actions.cancel')}
            </Button>
            <Button type="submit" disabled={mutation.isPending}>
              {mutation.isPending ? t('admin.actions.saving') : t('admin.actions.save')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}
