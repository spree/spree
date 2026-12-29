import type { Policy } from '@spree/admin-sdk'
import {
  adminClient,
  Can,
  ResourceTable,
  resourceSearchSchema,
  Subject,
  usePermissions,
} from '@spree/dashboard-core'
import { Button, RowActions, useConfirm, useRowClickBridge } from '@spree/dashboard-ui'
import { PlusIcon } from '@spree/dashboard-ui/icons'
import { createFileRoute, useNavigate } from '@tanstack/react-router'
import { useTranslation } from 'react-i18next'
import { z } from 'zod/v4'
import { CreatePolicySheet, EditPolicySheet } from '../../../../components/spree/policy-sheets'
import { useDeletePolicy } from '../../../../hooks/use-policies'
import '../../../../tables/policies'

const policiesSearchSchema = resourceSearchSchema.extend({
  edit: z.string().optional(),
  new: z.coerce.boolean().optional(),
})

export const Route = createFileRoute('/_authenticated/$storeId/settings/policies')({
  validateSearch: policiesSearchSchema,
  component: PoliciesPage,
})

function PoliciesPage() {
  const { t } = useTranslation()
  const search = Route.useSearch() as z.infer<typeof policiesSearchSchema>
  const navigate = useNavigate()
  const confirm = useConfirm()
  const deleteMutation = useDeletePolicy()
  const { permissions } = usePermissions()

  const editId = search.edit
  const isCreating = !!search.new

  const closeSheet = () =>
    navigate({
      search: (prev: Record<string, unknown>) => {
        const { edit: _e, new: _n, ...rest } = prev
        return rest as never
      },
    })

  const openCreate = () =>
    navigate({ search: (prev: Record<string, unknown>) => ({ ...prev, new: true }) as never })

  const openEdit = (id: string) =>
    navigate({ search: (prev: Record<string, unknown>) => ({ ...prev, edit: id }) as never })

  useRowClickBridge('data-policy-id', openEdit)

  async function handleDelete(policy: Policy) {
    const ok = await confirm({
      title: t('admin.policies.delete_confirm.title'),
      message: t('admin.policies.delete_confirm.message', { name: policy.name ?? '' }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(policy.id).catch(() => undefined)
  }

  return (
    <>
      <ResourceTable<Policy>
        tableKey="policies"
        queryKey="policies"
        queryFn={(params) => adminClient.policies.list(params)}
        searchParams={search}
        rowActions={(policy) => (
          <RowActions
            actions={[
              { key: 'edit', onSelect: () => openEdit(policy.id) },
              {
                key: 'delete',
                destructive: true,
                visible: permissions.can('destroy', Subject.Policy),
                disabled: deleteMutation.isPending,
                onSelect: () => handleDelete(policy),
              },
            ]}
          />
        )}
        actions={
          <Can I="create" a={Subject.Policy}>
            <Button size="sm" className="h-[2.125rem]" onClick={openCreate}>
              <PlusIcon className="size-4" />
              {t('admin.policies.add_cta')}
            </Button>
          </Can>
        }
      />

      {isCreating && <CreatePolicySheet open onOpenChange={(o) => !o && closeSheet()} />}
      {editId && <EditPolicySheet id={editId} open onOpenChange={(o) => !o && closeSheet()} />}
    </>
  )
}
