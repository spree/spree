import { zodResolver } from '@hookform/resolvers/zod'
import type { Permission, SellerRole } from '@spree/admin-sdk'
import { Subject, usePermissions } from '@spree/dashboard-core'
import {
  Alert,
  AlertDescription,
  AlertTitle,
  Badge,
  Button,
  Field,
  FieldDescription,
  FieldLabel,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
  Skeleton,
  Switch,
  toastManager,
  useConfirm,
} from '@spree/dashboard-ui'
import { TriangleAlertIcon } from '@spree/dashboard-ui/icons'
import { useEffect, useRef, useState } from 'react'
import { useForm, useWatch } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { usePermissionCatalog } from '../../hooks/use-roles'
import { useSellerRequirements } from '../../hooks/use-seller-requirements'
import {
  useCreateSellerRole,
  useLinkSellers,
  useSellerRole,
  useSellerRoles,
  useUnlinkedSellers,
  useUpdateSellerRole,
} from '../../hooks/use-seller-roles'
import { ROLE_DEFAULTS, type RoleFormValues, roleSchema } from '../../schemas/role'
import { permissionKeyLabel } from './permission-picker'
import { RoleFields, showRoleSaveError } from './role-sheet'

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
  roleId,
  onOpenChange,
}: {
  roleId?: string
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const { data: catalog } = usePermissionCatalog('seller')
  const { data: role, isLoading } = useSellerRole(roleId ?? '')
  const createMutation = useCreateSellerRole()
  const updateMutation = useUpdateSellerRole()
  const [allPermissions, setAllPermissions] = useState(false)

  const form = useForm<RoleFormValues>({
    resolver: zodResolver(roleSchema),
    defaultValues: ROLE_DEFAULTS,
  })

  const isEditing = !!roleId
  const isOwner = !!role?.owner
  const readOnly = isEditing
    ? permissions.cannot('update', Subject.SellerRole)
    : permissions.cannot('create', Subject.SellerRole)

  // A refetch, after linking sellers say, refreshes the form until the
  // user starts editing, and never throws away edits not saved yet.
  const loadedRoleId = useRef<string>(undefined)
  const allPermissionsEdited = useRef(false)
  useEffect(() => {
    if (!role) return
    const editing = form.formState.isDirty || allPermissionsEdited.current
    if (loadedRoleId.current === role.id && editing) return
    loadedRoleId.current = role.id
    allPermissionsEdited.current = false
    form.reset({
      name: role.name,
      description: role.description ?? '',
      permissions: role.permissions,
    })
    setAllPermissions(role.all_permissions)
  }, [role, form])

  const selected = useWatch({ control: form.control, name: 'permissions' })
  const catalogKeys = catalog?.data.map((entry) => entry.key) ?? []
  const effective = allPermissions ? catalogKeys : selected

  // The Owner role's required keys stay on whatever the preset.
  function applyPreset(keys: string[]) {
    const kept = isOwner ? OWNER_REQUIRED_PERMISSIONS : []
    form.setValue('permissions', [...new Set([...kept, ...keys])], { shouldDirty: true })
  }

  async function onSubmit(values: RoleFormValues) {
    const params = {
      name: values.name,
      description: values.description || null,
      permissions: values.permissions,
      ...(isOwner ? { all_permissions: allPermissions } : {}),
    }
    // An edit sends only what this editor changed, so it cannot undo a
    // change someone else saved to the other fields meanwhile.
    const dirty = form.formState.dirtyFields
    const changes = {
      ...(dirty.name ? { name: params.name } : {}),
      ...(dirty.description ? { description: params.description } : {}),
      // Switching to a fixed list saves the list, even one equal to the last.
      ...(dirty.permissions || (allPermissionsEdited.current && !allPermissions)
        ? { permissions: params.permissions }
        : {}),
      ...(isOwner && allPermissionsEdited.current ? { all_permissions: allPermissions } : {}),
    }

    try {
      if (roleId) {
        await updateMutation.mutateAsync({ id: roleId, params: changes })
        toastManager.add({ type: 'success', title: t('admin.roles.messages.updated') })
      } else {
        await createMutation.mutateAsync(params)
        toastManager.add({ type: 'success', title: t('admin.roles.messages.created') })
      }
      onOpenChange(false)
    } catch (err) {
      showRoleSaveError(err, form, t)
    }
  }

  return (
    <Sheet open onOpenChange={onOpenChange}>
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

              <RoleFields
                form={form}
                catalog={catalog?.data}
                readOnly={readOnly}
                disabledKeys={isOwner ? new Set(OWNER_REQUIRED_PERMISSIONS) : undefined}
                applyPreset={applyPreset}
                hidePermissions={allPermissions}
              >
                {isOwner && (
                  <Field orientation="horizontal">
                    <Switch
                      id="seller-role-all-permissions"
                      checked={allPermissions}
                      disabled={readOnly}
                      onCheckedChange={(checked) => {
                        setAllPermissions(checked)
                        allPermissionsEdited.current = checked !== role?.all_permissions
                        // Switching to a fixed list starts from what the role holds now:
                        // everything if it follows all permissions, else its own list.
                        if (!checked && role?.all_permissions)
                          form.setValue('permissions', catalogKeys, { shouldDirty: true })
                      }}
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
              </RoleFields>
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
  const { data: unlinked } = useUnlinkedSellers(role.id)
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
