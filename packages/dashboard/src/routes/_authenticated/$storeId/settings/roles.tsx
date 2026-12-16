import type { Permission, Role, SellerRole } from '@spree/admin-sdk'
import { PageHeader, Subject, usePermissions } from '@spree/dashboard-core'
import {
  Badge,
  Button,
  Card,
  CardContent,
  Empty,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  RowActions,
  Skeleton,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  Tabs,
  TabsList,
  TabsTrigger,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
  toastManager,
  useConfirm,
} from '@spree/dashboard-ui'
import { CopyIcon, LockIcon, PlusIcon, ShieldIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import { permissionKeyLabel } from '../../../../components/spree/permission-picker'
import { RoleSheet } from '../../../../components/spree/role-sheet'
import { SellerRoleSheet } from '../../../../components/spree/seller-role-sheet'
import { useDeleteRole, usePermissionCatalog, useRoles } from '../../../../hooks/use-roles'
import {
  useDeleteSellerRole,
  useSellerPermissionCatalog,
  useSellerRoles,
} from '../../../../hooks/use-seller-roles'

// `tab` picks staff or seller roles, `edit` carries the role being edited,
// `new` opens an empty sheet, and `from` pre-fills a new role from an
// existing one (duplicate).
const rolesSearchSchema = z.object({
  tab: z.enum(['staff', 'sellers']).optional(),
  edit: z.string().optional(),
  new: z.coerce.boolean().optional(),
  from: z.string().optional(),
})

export const Route = createFileRoute('/_authenticated/$storeId/settings/roles')({
  validateSearch: rolesSearchSchema,
  component: RolesSettingsPage,
})

function RolesSettingsPage() {
  const { t } = useTranslation()
  const navigate = useNavigate()
  const search = Route.useSearch()
  const { permissions } = usePermissions()
  const canReadStaffRoles = permissions.can('read', Subject.Role)
  const canReadSellerRoles = permissions.can('read', Subject.SellerRole)
  // The page opens for either permission; land on the tab the caller can read.
  const tab = search.tab ?? (canReadStaffRoles ? 'staff' : 'sellers')
  const subject = tab === 'sellers' ? Subject.SellerRole : Subject.Role

  const closeSheet = () =>
    navigate({
      search: (prev: Record<string, unknown>) => {
        const { edit: _edit, new: _new, from: _from, ...rest } = prev
        return rest as never
      },
    })

  const openCreate = (from?: string) =>
    navigate({
      search: (prev: Record<string, unknown>) => ({ ...prev, new: true, from }) as never,
    })

  const openEdit = (id: string) =>
    navigate({ search: (prev: Record<string, unknown>) => ({ ...prev, edit: id }) as never })

  return (
    <div className="flex flex-col gap-6">
      <PageHeader
        docsPath="settings/users"
        title={t('admin.pages.roles.title')}
        description={t('admin.pages.roles.subtitle')}
        actions={
          permissions.can('create', subject) && (
            <Button onClick={() => openCreate()}>
              <PlusIcon className="size-4" />
              {t('admin.pages.roles.add_cta')}
            </Button>
          )
        }
      />

      {canReadStaffRoles && canReadSellerRoles && (
        <Tabs
          value={tab}
          onValueChange={(value) =>
            navigate({ search: { tab: value as 'staff' | 'sellers' } as never })
          }
        >
          <TabsList>
            <TabsTrigger value="staff">{t('admin.pages.roles.tabs.staff')}</TabsTrigger>
            <TabsTrigger value="sellers">{t('admin.pages.roles.tabs.sellers')}</TabsTrigger>
          </TabsList>
        </Tabs>
      )}

      {tab === 'staff' ? (
        <StaffRolesCard onEdit={openEdit} onDuplicate={openCreate} />
      ) : (
        <SellerRolesCard onEdit={openEdit} />
      )}

      {(search.new || search.edit) &&
        (tab === 'staff' ? (
          <RoleSheet
            open
            roleId={search.edit}
            duplicateFromId={search.new ? search.from : undefined}
            onOpenChange={(next) => !next && closeSheet()}
          />
        ) : (
          <SellerRoleSheet
            open
            roleId={search.edit}
            onOpenChange={(next) => !next && closeSheet()}
          />
        ))}
    </div>
  )
}

function StaffRolesCard({
  onEdit,
  onDuplicate,
}: {
  onEdit: (id: string) => void
  onDuplicate: (id: string) => void
}) {
  const { t } = useTranslation()
  const { data, isLoading } = useRoles()
  const roles = data?.data ?? []

  return (
    <Card>
      <CardContent className="p-0">
        {isLoading ? (
          <div className="flex flex-col gap-3 p-4">
            <Skeleton className="h-10 w-full" />
            <Skeleton className="h-10 w-full" />
          </div>
        ) : roles.length === 0 ? (
          <Empty>
            <EmptyHeader>
              <EmptyMedia variant="icon">
                <ShieldIcon />
              </EmptyMedia>
              <EmptyTitle>{t('admin.pages.roles.empty')}</EmptyTitle>
              <EmptyDescription>{t('admin.pages.roles.empty_description')}</EmptyDescription>
            </EmptyHeader>
          </Empty>
        ) : (
          <Table roundedTop>
            <TableHeader>
              <TableRow>
                <TableHead>{t('admin.pages.roles.table.role')}</TableHead>
                <TableHead>{t('admin.pages.roles.table.permissions')}</TableHead>
                <TableHead>{t('admin.pages.roles.table.members')}</TableHead>
                <TableHead className="w-12" />
              </TableRow>
            </TableHeader>
            <TableBody>
              {roles.map((role) => (
                <RoleRow
                  key={role.id}
                  role={role}
                  onEdit={() => onEdit(role.id)}
                  onDuplicate={() => onDuplicate(role.id)}
                />
              ))}
            </TableBody>
          </Table>
        )}
      </CardContent>
    </Card>
  )
}

/** The roles sellers' teams use; the Owner role first. */
function SellerRolesCard({ onEdit }: { onEdit: (id: string) => void }) {
  const { t } = useTranslation()
  const { data, isLoading } = useSellerRoles()
  const roles = data?.data ?? []

  return (
    <Card>
      <CardContent className="p-0">
        {isLoading ? (
          <div className="flex flex-col gap-3 p-4">
            <Skeleton className="h-10 w-full" />
            <Skeleton className="h-10 w-full" />
          </div>
        ) : (
          <Table roundedTop>
            <TableHeader>
              <TableRow>
                <TableHead>{t('admin.pages.roles.table.role')}</TableHead>
                <TableHead>{t('admin.pages.roles.table.permissions')}</TableHead>
                <TableHead className="w-12" />
              </TableRow>
            </TableHeader>
            <TableBody>
              {roles.map((role) => (
                <SellerRoleRow key={role.id} role={role} onEdit={() => onEdit(role.id)} />
              ))}
            </TableBody>
          </Table>
        )}
      </CardContent>
    </Card>
  )
}

function SellerRoleRow({ role, onEdit }: { role: SellerRole; onEdit: () => void }) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const deleteMutation = useDeleteSellerRole()
  const { data: catalog } = useSellerPermissionCatalog()
  const confirm = useConfirm()

  async function handleDelete() {
    const ok = await confirm({
      title: t('admin.roles.confirm.delete_title'),
      message: t('admin.seller_roles.confirm.delete_message', { name: role.name }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return

    try {
      await deleteMutation.mutateAsync(role.id)
      toastManager.add({ type: 'success', title: t('admin.roles.messages.deleted') })
    } catch (err) {
      toastManager.add({
        type: 'error',
        title: err instanceof Error ? err.message : t('admin.roles.errors.failed_to_delete'),
      })
    }
  }

  return (
    <TableRow className="cursor-pointer" onClick={onEdit}>
      <TableCell>
        <div className="flex flex-col">
          <span className="flex items-center gap-1.5 font-medium">
            {role.name}
            {role.owner && (
              <Badge variant="secondary">{t('admin.seller_roles.badges.owner')}</Badge>
            )}
          </span>
          {role.description && (
            <span className="text-xs text-muted-foreground">{role.description}</span>
          )}
        </div>
      </TableCell>
      <TableCell>
        {role.all_permissions ? (
          <Badge>{t('admin.seller_roles.badges.all_permissions')}</Badge>
        ) : (
          <PermissionBadges keys={role.permissions} entries={catalog?.data} />
        )}
      </TableCell>
      <TableCell className="text-right" onClick={(event) => event.stopPropagation()}>
        <RowActions
          actions={[
            { key: 'edit', onSelect: onEdit },
            {
              key: 'delete',
              label: t('admin.actions.delete'),
              destructive: true,
              visible: !role.owner,
              disabled:
                deleteMutation.isPending || permissions.cannot('destroy', Subject.SellerRole),
              onSelect: handleDelete,
            },
          ]}
        />
      </TableCell>
    </TableRow>
  )
}

function RoleRow({
  role,
  onEdit,
  onDuplicate,
}: {
  role: Role
  onEdit: () => void
  onDuplicate: () => void
}) {
  const { t } = useTranslation()
  const { permissions } = usePermissions()
  const deleteMutation = useDeleteRole()
  const confirm = useConfirm()

  async function handleDelete() {
    const ok = await confirm({
      title: t('admin.roles.confirm.delete_title'),
      message: t('admin.roles.confirm.delete_message', { name: role.name }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return

    try {
      await deleteMutation.mutateAsync(role.id)
      toastManager.add({ type: 'success', title: t('admin.roles.messages.deleted') })
    } catch (err) {
      toastManager.add({
        type: 'error',
        title: err instanceof Error ? err.message : t('admin.roles.errors.failed_to_delete'),
      })
    }
  }

  return (
    <TableRow className="cursor-pointer" onClick={onEdit}>
      <TableCell>
        <div className="flex flex-col">
          <span className="flex items-center gap-1.5 font-medium capitalize">
            {role.name}
            {!role.mutable && <LockIcon className="size-3.5 text-muted-foreground" />}
          </span>
          {role.description && (
            <span className="text-xs text-muted-foreground">{role.description}</span>
          )}
        </div>
      </TableCell>
      <TableCell>
        <PermissionSummary role={role} />
      </TableCell>
      <TableCell>
        <Badge variant="secondary">{role.users_count}</Badge>
      </TableCell>
      <TableCell className="text-right" onClick={(event) => event.stopPropagation()}>
        <RowActions
          actions={[
            { key: 'edit', onSelect: onEdit },
            {
              key: 'duplicate',
              label: t('admin.actions.duplicate'),
              icon: <CopyIcon className="size-4" />,
              visible: permissions.can('create', Subject.Role),
              onSelect: onDuplicate,
            },
            {
              key: 'delete',
              label: t('admin.actions.delete'),
              destructive: true,
              disabled:
                !role.mutable ||
                role.users_count > 0 ||
                deleteMutation.isPending ||
                permissions.cannot('destroy', Subject.Role),
              onSelect: handleDelete,
            },
          ]}
        />
      </TableCell>
    </TableRow>
  )
}

// Mirrors the API-keys page's scope badges: a compact preview with overflow.
const PERMISSION_PREVIEW_COUNT = 3

function PermissionSummary({ role }: { role: Role }) {
  const { t } = useTranslation()
  const { data: catalog } = usePermissionCatalog()

  if (role.name === 'admin') {
    return <Badge>{t('admin.roles.badges.full_access')}</Badge>
  }
  return <PermissionBadges keys={role.permissions} entries={catalog?.data} />
}

function PermissionBadges({ keys, entries }: { keys: string[]; entries?: Permission[] }) {
  const { t } = useTranslation()

  if (keys.length === 0) {
    return <span className="text-base text-muted-foreground">{t('admin.roles.badges.none')}</span>
  }

  const preview = keys.slice(0, PERMISSION_PREVIEW_COUNT)
  const overflow = keys.length - preview.length
  return (
    <div className="flex flex-wrap items-center gap-1">
      {preview.map((key) => (
        <Badge key={key} variant="outline">
          {permissionKeyLabel(t, entries, key)}
        </Badge>
      ))}
      {overflow > 0 && (
        <Tooltip>
          <TooltipTrigger asChild>
            {/* Focusable and named: the rest of the list opens on focus as
                well as hover, so it is not pointer-only. The row itself opens
                the editor on click, so reading what is hidden must not count
                as clicking the row — by pointer or by keyboard. */}
            <button
              type="button"
              onClick={(event) => event.stopPropagation()}
              onKeyDown={(event) => {
                if (event.key === 'Enter' || event.key === ' ') event.stopPropagation()
              }}
              className="cursor-help rounded-sm text-xs text-muted-foreground focus-visible:outline-2 focus-visible:outline-ring focus-visible:outline-offset-2"
            >
              {t('admin.roles.badges.more', { count: overflow })}
            </button>
          </TooltipTrigger>
          <TooltipContent className="max-w-xs">
            <ul>
              {keys.slice(PERMISSION_PREVIEW_COUNT).map((key) => (
                <li key={key}>{permissionKeyLabel(t, entries, key)}</li>
              ))}
            </ul>
          </TooltipContent>
        </Tooltip>
      )}
    </div>
  )
}
