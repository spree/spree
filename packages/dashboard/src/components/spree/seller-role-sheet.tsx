import { zodResolver } from '@hookform/resolvers/zod'
import type { Permission, SellerRole } from '@spree/admin-sdk'
import { SpreeError } from '@spree/admin-sdk'
import { mapSpreeErrorsToForm, Subject, usePermissions } from '@spree/dashboard-core'
import {
  Alert,
  AlertDescription,
  AlertTitle,
  Badge,
  Button,
  Field,
  FieldDescription,
  FieldError,
  FieldLabel,
  Input,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  Skeleton,
  Switch,
  Textarea,
  toastManager,
  useConfirm,
} from '@spree/dashboard-ui'
import { TriangleAlertIcon } from '@spree/dashboard-ui/icons'
import i18n from 'i18next'
import { useEffect } from 'react'
import { Controller, useForm, useWatch } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import { useSellerRequirements } from '../../hooks/use-seller-requirements'
import {
  useCreateSellerRole,
  useLinkSellers,
  useSellerPermissionCatalog,
  useSellerRole,
  useSellerRoles,
  useUnlinkedSellers,
  useUpdateSellerRole,
} from '../../hooks/use-seller-roles'
import { allReadKeys, allWriteKeys, PermissionGrid, permissionKeyLabel } from './permission-picker'

const sellerRoleSchema = z.object({
  name: z.string().min(1, { error: () => i18n.t('admin.roles.validation.name_required') }),
  description: z.string(),
  all_permissions: z.boolean(),
  permissions: z.array(z.string()),
})

type SellerRoleFormValues = z.infer<typeof sellerRoleSchema>

const SELLER_ROLE_DEFAULTS: SellerRoleFormValues = {
  name: '',
  description: '',
  all_permissions: false,
  permissions: [],
}

/** The Owner role always keeps these, or nobody could run onboarding or add an owner. */
const OWNER_REQUIRED_PERMISSIONS = ['write_seller_profile', 'write_seller_team']

/** What a seller needs to meet each onboarding requirement that is not its profile. */
const REQUIREMENT_PERMISSIONS: Record<string, string> = {
  minimum_products: 'write_products',
  delivery_method: 'write_delivery_methods',
  package_type: 'write_package_types',
}

// A write key implies its read key, as on the server.
function holds(keys: string[], key: string) {
  return keys.includes(key) || (key.startsWith('read_') && keys.includes(`write_${key.slice(5)}`))
}

/**
 * Create or edit a role sellers' teams use. The Owner role can follow the
 * catalog ("all permissions, including ones added later") and warns when it
 * lacks something another role or an onboarding requirement needs.
 */
export function SellerRoleSheet({
  open,
  roleId,
  onOpenChange,
}: {
  open: boolean
  roleId?: string
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const { data: catalog } = useSellerPermissionCatalog()
  const { data: role, isLoading } = useSellerRole(roleId ?? '')
  const createMutation = useCreateSellerRole()
  const updateMutation = useUpdateSellerRole()

  const form = useForm<SellerRoleFormValues>({
    resolver: zodResolver(sellerRoleSchema),
    defaultValues: SELLER_ROLE_DEFAULTS,
  })

  const isEditing = !!roleId
  const isOwner = !!role?.owner
  const readOnly = isEditing
    ? permissions.cannot('update', Subject.SellerRole)
    : permissions.cannot('create', Subject.SellerRole)

  useEffect(() => {
    if (!role) return
    form.reset({
      name: role.name,
      description: role.description ?? '',
      all_permissions: role.all_permissions,
      permissions: role.permissions,
    })
  }, [role, form])

  const allPermissions = useWatch({ control: form.control, name: 'all_permissions' })
  const selected = useWatch({ control: form.control, name: 'permissions' })
  const effective = allPermissions ? (catalog?.data.map((entry) => entry.key) ?? []) : selected

  async function onSubmit(values: SellerRoleFormValues) {
    const params = {
      name: values.name,
      description: values.description || null,
      permissions: values.permissions,
      ...(isOwner ? { all_permissions: values.all_permissions } : {}),
    }

    try {
      if (roleId) {
        await updateMutation.mutateAsync({ id: roleId, params })
        toastManager.add({ type: 'success', title: t('admin.roles.messages.updated') })
      } else {
        await createMutation.mutateAsync(params)
        toastManager.add({ type: 'success', title: t('admin.roles.messages.created') })
      }
      form.reset(SELLER_ROLE_DEFAULTS)
      onOpenChange(false)
    } catch (err) {
      if (mapSpreeErrorsToForm(err, form.setError)) return
      toastManager.add({
        type: 'error',
        title: err instanceof SpreeError ? err.message : t('admin.roles.errors.failed_to_save'),
      })
    }
  }

  return (
    <Sheet
      open={open}
      onOpenChange={(next) => {
        if (!next) form.reset(SELLER_ROLE_DEFAULTS)
        onOpenChange(next)
      }}
    >
      <SheetContent>
        <SheetHeader>
          <SheetTitle className="flex items-center gap-2">
            {isEditing
              ? (role?.name ?? t('admin.pages.roles.edit_sheet_title'))
              : t('admin.pages.roles.new_title')}
            {isOwner && <Badge variant="secondary">{t('admin.seller_roles.badges.owner')}</Badge>}
          </SheetTitle>
          <SheetDescription>
            {isOwner
              ? t('admin.seller_roles.form.owner_hint')
              : t('admin.seller_roles.form.description')}
          </SheetDescription>
        </SheetHeader>

        {isEditing && isLoading ? (
          <div className="flex flex-col gap-3 p-4">
            <Skeleton className="h-9 w-full" />
            <Skeleton className="h-32 w-full" />
          </div>
        ) : (
          <form onSubmit={form.handleSubmit(onSubmit)} className="flex min-h-0 flex-1 flex-col">
            <div className="flex flex-1 flex-col gap-4 overflow-y-auto p-4">
              {form.formState.errors.root?.message && (
                <p className="text-base text-destructive" role="alert">
                  {form.formState.errors.root.message}
                </p>
              )}

              {isOwner && role && role.unlinked_sellers_count > 0 && (
                <UnlinkedSellersNotice role={role} catalog={catalog?.data} readOnly={readOnly} />
              )}

              {isOwner && catalog && (
                <OwnerWarnings ownerRoleId={role?.id} keys={effective} catalog={catalog.data} />
              )}

              <Field>
                <FieldLabel htmlFor="seller-role-name">
                  {t('admin.fields.role.name.label')}
                </FieldLabel>
                <Input
                  id="seller-role-name"
                  disabled={readOnly}
                  aria-invalid={!!form.formState.errors.name || undefined}
                  {...form.register('name')}
                />
                <FieldError errors={[form.formState.errors.name]} />
              </Field>

              <Field>
                <FieldLabel htmlFor="seller-role-description">
                  {t('admin.fields.role.description.label')}
                </FieldLabel>
                <Textarea
                  id="seller-role-description"
                  rows={2}
                  disabled={readOnly}
                  {...form.register('description')}
                />
              </Field>

              {isOwner && (
                <Field orientation="horizontal">
                  <Controller
                    name="all_permissions"
                    control={form.control}
                    render={({ field }) => (
                      <Switch
                        id="seller-role-all-permissions"
                        checked={field.value}
                        disabled={readOnly}
                        onCheckedChange={(checked) => {
                          field.onChange(checked)
                          // Switching to a fixed list starts from what the role holds now.
                          if (!checked && catalog) {
                            form.setValue(
                              'permissions',
                              catalog.data.map((entry) => entry.key),
                              { shouldDirty: true },
                            )
                          }
                        }}
                      />
                    )}
                  />
                  <div className="flex flex-col gap-0.5">
                    <FieldLabel htmlFor="seller-role-all-permissions">
                      {t('admin.seller_roles.form.all_permissions')}
                    </FieldLabel>
                    <FieldDescription>
                      {t('admin.seller_roles.form.all_permissions_help')}
                    </FieldDescription>
                  </div>
                </Field>
              )}

              {!allPermissions && (
                <Field>
                  <div className="flex items-center justify-between">
                    <FieldLabel>{t('admin.roles.form.permissions_section')}</FieldLabel>
                    {!readOnly && catalog && (
                      <div className="flex gap-1">
                        <Button
                          type="button"
                          variant="ghost"
                          size="sm"
                          onClick={() =>
                            form.setValue('permissions', allReadKeys(catalog.data), {
                              shouldDirty: true,
                            })
                          }
                        >
                          {t('admin.roles.presets.read_only')}
                        </Button>
                        <Button
                          type="button"
                          variant="ghost"
                          size="sm"
                          onClick={() =>
                            form.setValue('permissions', allWriteKeys(catalog.data), {
                              shouldDirty: true,
                            })
                          }
                        >
                          {t('admin.roles.presets.full_access')}
                        </Button>
                      </div>
                    )}
                  </div>
                  {catalog ? (
                    <Controller
                      name="permissions"
                      control={form.control}
                      render={({ field }) => (
                        <PermissionGrid
                          entries={catalog.data}
                          value={field.value}
                          onChange={field.onChange}
                          disabled={readOnly}
                          disabledKeys={isOwner ? new Set(OWNER_REQUIRED_PERMISSIONS) : undefined}
                        />
                      )}
                    />
                  ) : (
                    <Skeleton className="h-32 w-full" />
                  )}
                  <FieldError errors={[form.formState.errors.permissions]} />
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
              {!readOnly && (
                <Button type="submit" disabled={form.formState.isSubmitting}>
                  {form.formState.isSubmitting
                    ? t('admin.actions.saving')
                    : t('admin.actions.save')}
                </Button>
              )}
            </SheetFooter>
          </form>
        )}
      </SheetContent>
    </Sheet>
  )
}

/**
 * What the Owner role lacks that something else needs: a permission another
 * role hands out (an owner could not give it), or one an active onboarding
 * requirement needs.
 */
function OwnerWarnings({
  ownerRoleId,
  keys,
  catalog,
}: {
  ownerRoleId?: string
  keys: string[]
  catalog: Permission[]
}) {
  const { t } = useTranslation()
  const { data: roles } = useSellerRoles()
  const { data: requirements } = useSellerRequirements()

  const heldElsewhere = new Set<string>()
  for (const other of roles?.data ?? []) {
    if (other.id === ownerRoleId) continue
    for (const key of other.permissions) if (!holds(keys, key)) heldElsewhere.add(key)
  }

  const neededByRequirements = new Set<string>()
  for (const requirement of requirements?.data ?? []) {
    const key = REQUIREMENT_PERMISSIONS[requirement.kind]
    if (requirement.active && key && !holds(keys, key)) neededByRequirements.add(key)
  }

  const label = (key: string) => permissionKeyLabel(t, catalog, key)

  return (
    <>
      {heldElsewhere.size > 0 && (
        <Alert variant="warning">
          <TriangleAlertIcon />
          <AlertTitle>{t('admin.seller_roles.warnings.held_by_other_roles_title')}</AlertTitle>
          <AlertDescription>
            {t('admin.seller_roles.warnings.held_by_other_roles', {
              permissions: [...heldElsewhere].map(label).join(', '),
            })}
          </AlertDescription>
        </Alert>
      )}
      {neededByRequirements.size > 0 && (
        <Alert variant="warning">
          <TriangleAlertIcon />
          <AlertTitle>{t('admin.seller_roles.warnings.needed_by_requirements_title')}</AlertTitle>
          <AlertDescription>
            {t('admin.seller_roles.warnings.needed_by_requirements', {
              permissions: [...neededByRequirements].map(label).join(', '),
            })}
          </AlertDescription>
        </Alert>
      )}
    </>
  )
}

/**
 * Owners not linked to this role, whom editing it does not reach. Linking
 * gives a narrowed owner back what was taken away, so the confirmation names
 * each seller and what it would gain.
 */
function UnlinkedSellersNotice({
  role,
  catalog,
  readOnly,
}: {
  role: SellerRole
  catalog?: Permission[]
  readOnly: boolean
}) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const { data: unlinked } = useUnlinkedSellers(role.id, true)
  const linkSellers = useLinkSellers()

  const sellers = unlinked?.data ?? []

  async function handleLink() {
    const ok = await confirm({
      title: t('admin.seller_roles.unlinked.confirm_title', { count: sellers.length }),
      message: t('admin.seller_roles.unlinked.confirm_message'),
      confirmLabel: t('admin.seller_roles.unlinked.link'),
    })
    if (!ok) return
    await linkSellers.mutateAsync(role.id).catch(() => undefined)
  }

  return (
    <Alert variant="info">
      <TriangleAlertIcon />
      <AlertTitle>
        {t('admin.seller_roles.unlinked.title', { count: role.unlinked_sellers_count })}
      </AlertTitle>
      <AlertDescription className="flex flex-col items-start gap-2">
        {t('admin.seller_roles.unlinked.description')}
        {sellers.length > 0 && (
          <ul className="list-disc pl-5">
            {sellers.map((seller) => (
              <li key={seller.id}>
                <span className="font-medium">{seller.name}</span>
                {seller.gained_permissions.length > 0
                  ? `: ${t('admin.seller_roles.unlinked.would_gain', {
                      permissions: seller.gained_permissions
                        .map((key) => permissionKeyLabel(t, catalog, key))
                        .join(', '),
                    })}`
                  : ` — ${t('admin.seller_roles.unlinked.gains_nothing')}`}
              </li>
            ))}
          </ul>
        )}
        {!readOnly && (
          <Button
            type="button"
            size="sm"
            variant="outline"
            disabled={!unlinked || linkSellers.isPending}
            onClick={handleLink}
          >
            {t('admin.seller_roles.unlinked.link')}
          </Button>
        )}
      </AlertDescription>
    </Alert>
  )
}
