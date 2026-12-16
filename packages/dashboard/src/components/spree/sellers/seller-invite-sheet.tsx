import { zodResolver } from '@hookform/resolvers/zod'
import type { Seller } from '@spree/admin-sdk'
import { mapSpreeErrorsToForm } from '@spree/dashboard-core'
import {
  Button,
  Field,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
} from '@spree/dashboard-ui'
import { Controller, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { useSellerMemberRoles } from '../../../hooks/use-seller-roles'
import { useCreateSellerInvitation, useInviteSeller } from '../../../hooks/use-sellers'
import { type SellerInviteValues, sellerInviteSchema } from '../../../schemas/seller'

/**
 * Invites someone onto the seller's team. Before the seller is opened, that is
 * the lifecycle step that moves it to `invited`; once it is past that (say,
 * approved) the invitation only adds a member and the status stays put.
 */
export function SellerInviteSheet({
  seller,
  addToTeam,
  open,
  onOpenChange,
}: {
  seller: Seller
  addToTeam: boolean
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const inviteSeller = useInviteSeller(seller.id)
  const inviteTeammate = useCreateSellerInvitation(seller.id)
  const copy = addToTeam ? 'admin.sellers.team.invite_sheet' : 'admin.sellers.invite_sheet'
  const form = useForm<SellerInviteValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(sellerInviteSchema) as any,
    defaultValues: { email: addToTeam ? '' : (seller.contact_email ?? '') },
  })

  const { data: roles } = useSellerMemberRoles(seller.id)
  const roleOptions = (roles?.data ?? []).map((role) => ({ value: role.id, label: role.name }))

  async function onSubmit(values: SellerInviteValues) {
    try {
      await (addToTeam
        ? // Sends the role the picker shows when nobody changed it.
          inviteTeammate.mutateAsync({
            ...values,
            role_id: values.role_id ?? roleOptions[0]?.value,
          })
        : inviteSeller.mutateAsync({ email: values.email }))
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  const { errors } = form.formState

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{t(`${copy}.title`)}</SheetTitle>
          <SheetDescription>{t(`${copy}.description`)}</SheetDescription>
        </SheetHeader>
        <form
          onSubmit={(event) => {
            // This sheet renders inside the detail page's own tree; without
            // stopping the bubble the browser would submit an outer form.
            form.handleSubmit(onSubmit)(event)
            event.stopPropagation()
          }}
          className="flex min-h-0 flex-1 flex-col"
        >
          <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
            <FieldGroup>
              {errors.root?.message && (
                <p className="text-destructive text-base" role="alert">
                  {errors.root.message}
                </p>
              )}
              <Field>
                <FieldLabel htmlFor="invite-email">{t('admin.fields.email.label')}</FieldLabel>
                <Input
                  id="invite-email"
                  type="email"
                  autoFocus
                  aria-invalid={!!errors.email || undefined}
                  {...form.register('email')}
                />
                <FieldDescription>{t('admin.sellers.invite_sheet.email_help')}</FieldDescription>
                <FieldError errors={[errors.email]} />
              </Field>
              {addToTeam && roleOptions.length > 0 && (
                <Field>
                  <FieldLabel htmlFor="invite-role">{t('admin.sellers.team.role')}</FieldLabel>
                  <Controller
                    name="role_id"
                    control={form.control}
                    render={({ field }) => (
                      <Select
                        items={roleOptions}
                        value={field.value ?? roleOptions[0]?.value}
                        onValueChange={field.onChange}
                      >
                        <SelectTrigger id="invite-role" className="w-full">
                          <SelectValue />
                        </SelectTrigger>
                        <SelectContent>
                          {roleOptions.map((option) => (
                            <SelectItem key={option.value} value={option.value}>
                              {option.label}
                            </SelectItem>
                          ))}
                        </SelectContent>
                      </Select>
                    )}
                  />
                  <FieldDescription>{t('admin.sellers.team.role_help')}</FieldDescription>
                </Field>
              )}
            </FieldGroup>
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
                ? t('admin.actions.saving')
                : t('admin.sellers.actions.send_invitation')}
            </Button>
          </SheetFooter>
        </form>
      </SheetContent>
    </Sheet>
  )
}
