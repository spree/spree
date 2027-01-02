import { zodResolver } from '@hookform/resolvers/zod'
import type {
  Address,
  Company,
  CompanyInvitation,
  CompanyMembership,
  CompanyRole,
  Customer,
} from '@spree/admin-sdk'
import { COMPANY_KINDS, COMPANY_STATUSES, subsetOf } from '@spree/core'
import {
  mapSpreeErrorsToForm,
  PageHeader,
  RecordMetadataCard,
  Slot,
  Subject,
  usePermissions,
  useServerErrors,
} from '@spree/dashboard-core'
import {
  AddressBookTable,
  AddressBookTableRow,
  Alert,
  AlertAction,
  AlertDescription,
  Badge,
  Button,
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Dialog,
  DialogBody,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
  Empty,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  ErrorState,
  Field,
  FieldContent,
  FieldDescription,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  Pagination,
  ResourceLayout,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  StatusBadge,
  Switch,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  useConfirm,
} from '@spree/dashboard-ui'
import {
  BanIcon,
  Building2Icon,
  CircleAlertIcon,
  EllipsisVerticalIcon,
  InfoIcon,
  MapPinIcon,
  PauseIcon,
  PlusIcon,
  TrashIcon,
  UserPenIcon,
  UsersIcon,
} from '@spree/dashboard-ui/icons'
import { createFileRoute, Link, useNavigate } from '@tanstack/react-router'
import { useEffect, useState } from 'react'
import { Controller, useForm } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { CompanyAddressSheet } from '../../../../components/spree/company-address-sheet'
import { CompanyKindBadge } from '../../../../components/spree/company-kind-badge'
import { ApiCustomFieldsCard } from '../../../../components/spree/custom-fields/custom-fields-inline'
import { CustomerCombobox } from '../../../../components/spree/customers/customer-combobox'
import { CustomerIdentity } from '../../../../components/spree/customers/customer-identity'
import { ResourceDetailSkeleton } from '../../../../components/spree/route-pending'
import { TaxExemptionCertificatesCard } from '../../../../components/spree/tax-exemption-certificates-card'
import { TaxIdentifiersCard } from '../../../../components/spree/tax-identifiers-card'
import {
  type CompanyStatusAction,
  useAddCompanyMember,
  useCompany,
  useCompanyAddresses,
  useCompanyChildren,
  useCompanyInvitations,
  useCompanyMemberships,
  useCompanyRoles,
  useCompanyStatusAction,
  useCompanyTaxIdentifiers,
  useCreateCompany,
  useCreateCompanyTaxIdentifier,
  useDeleteCompany,
  useDeleteCompanyAddress,
  useDeleteCompanyMembership,
  useDeleteCompanyTaxIdentifier,
  useRevokeCompanyInvitation,
  useUpdateCompany,
  useUpdateCompanyAddress,
  useUpdateCompanyMembershipRole,
  useUpdateCompanyTaxIdentifier,
  useValidateCompanyTaxIdentifier,
} from '../../../../hooks/use-companies'
import {
  COMPANY_CHILD_DEFAULTS,
  COMPANY_DEFAULTS,
  type CompanyChildFormValues,
  type CompanyFormValues,
  companyChildFormSchema,
  companyFormSchema,
  companyValuesToParams,
} from '../../../../schemas/company'

// Mirrors the workflow guards, so staff are never offered a move the server
// would refuse.
const APPROVABLE = subsetOf(COMPANY_STATUSES, ['pending', 'denied', 'suspended', 'closed'])
const CLOSABLE = subsetOf(COMPANY_STATUSES, ['active', 'suspended'])

export const Route = createFileRoute('/_authenticated/$storeId/companies/$companyId')({
  component: CompanyDetailPage,
})

function CompanyDetailPage() {
  const { t } = useTranslation()
  const { companyId } = Route.useParams()
  const { data: company, isLoading, error, refetch } = useCompany(companyId)

  if (isLoading) return <ResourceDetailSkeleton />
  if (error || !company) {
    return (
      <ErrorState
        title={t('admin.companies.detail.load_error')}
        error={error as Error | undefined}
        onRetry={() => refetch()}
      />
    )
  }

  return <CompanyBody key={company.id} company={company} />
}

function CompanyBody({ company }: { company: Company }) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const navigate = useNavigate()
  const { permissions } = usePermissions()
  const confirm = useConfirm()
  const deleteMutation = useDeleteCompany()
  const statusMutation = useCompanyStatusAction(company.id)

  const canEdit = permissions.can('update', Subject.Company)
  const status = company.status
  const isDivision = company.kind === 'division'
  // The nearest self-or-ancestor legal entity — where a division's tax
  // registrations actually live. Ancestors arrive root-first.
  const legalEntity = isDivision
    ? [...company.ancestors].reverse().find((ancestor) => ancestor.kind === 'company')
    : undefined

  async function handleDelete() {
    await deleteMutation.mutateAsync(company.id)
    navigate({ to: '/$storeId/companies', params: { storeId } })
  }

  // Taking standing away is confirmed first; giving it is one click.
  async function changeStatus(action: CompanyStatusAction) {
    if (action !== 'approve') {
      const ok = await confirm({
        title: t(`admin.companies.${action}_confirm.title`),
        message: t(`admin.companies.${action}_confirm.message`, { name: company.name }),
        variant: 'destructive',
        confirmLabel: t(`admin.companies.actions.${action}`),
      })
      if (!ok) return
    }
    await statusMutation.mutateAsync(action).catch(() => undefined)
  }

  return (
    <ResourceLayout
      header={
        <PageHeader
          title={company.name}
          subtitle={<AncestorBreadcrumb company={company} />}
          badges={
            <>
              <StatusBadge status={status} label={t(`admin.companies.status.${status}`)} />
              <CompanyKindBadge kind={company.kind} />
            </>
          }
          actions={
            canEdit && APPROVABLE.includes(status) ? (
              <Button disabled={statusMutation.isPending} onClick={() => changeStatus('approve')}>
                {status === 'pending'
                  ? t('admin.companies.actions.approve')
                  : t('admin.companies.actions.reactivate')}
              </Button>
            ) : undefined
          }
          destructiveItems={
            canEdit ? (
              <>
                {status === 'pending' && (
                  <DropdownMenuItem variant="destructive" onClick={() => changeStatus('deny')}>
                    <BanIcon className="size-4" />
                    {t('admin.companies.actions.deny')}
                  </DropdownMenuItem>
                )}
                {status === 'active' && (
                  <DropdownMenuItem variant="destructive" onClick={() => changeStatus('suspend')}>
                    <PauseIcon className="size-4" />
                    {t('admin.companies.actions.suspend')}
                  </DropdownMenuItem>
                )}
                {CLOSABLE.includes(status) && (
                  <DropdownMenuItem variant="destructive" onClick={() => changeStatus('close')}>
                    <BanIcon className="size-4" />
                    {t('admin.companies.actions.close')}
                  </DropdownMenuItem>
                )}
              </>
            ) : undefined
          }
          backTo="companies"
          resource={company}
          endpoint={`/api/v3/admin/companies/${company.id}`}
          onDelete={permissions.can('destroy', Subject.Company) ? handleDelete : undefined}
          deleteConfirmTitle={t('admin.companies.delete_confirm.title')}
          deleteConfirmMessage={t('admin.companies.delete_confirm.message', { name: company.name })}
          deleteLabel={t('admin.companies.detail.delete_label')}
        />
      }
      main={
        <>
          {company.awaiting_email_confirmation && (
            <Alert variant="warning">
              <CircleAlertIcon />
              <AlertDescription>
                {t('admin.companies.awaiting_email_confirmation')}
                {canEdit &&
                  status === 'pending' &&
                  ` ${t('admin.companies.approve_before_confirmation')}`}
              </AlertDescription>
            </Alert>
          )}
          <SubUnitsCard company={company} canEdit={canEdit} />
          <MembersCard company={company} canEdit={canEdit} />
          {!isDivision && <TaxExemptionCertificatesCard companyId={company.id} canEdit={canEdit} />}
          <AddressBookCard company={company} canEdit={canEdit} />
          {!isDivision && <CompanyTaxIdentifiersCard companyId={company.id} canEdit={canEdit} />}
          <ApiCustomFieldsCard ownerType="company" ownerId={company.id} collapsible />
          <RecordMetadataCard
            metadata={company.metadata}
            externalReferences={company.external_references}
          />
          {/* Company-wide panels an extension owns: roles, purchase limits,
              approval settings (docs: Enterprise b2b-companies plan). */}
          <Slot name="company.form_main" context={{ company, kind: company.kind, canEdit }} />
        </>
      }
      sidebar={
        <>
          <CompanyProfileCard company={company} canEdit={canEdit} />
          {/* A sub-unit holds no registrations of its own; this points to the
              legal entity that does. */}
          {isDivision && <DivisionTaxPointerCard legalEntity={legalEntity} />}
          <Slot name="company.form_sidebar" context={{ company, kind: company.kind, canEdit }} />
        </>
      }
    />
  )
}

/** "Acme / EMEA" — the path above this node, each level a link. */
function AncestorBreadcrumb({ company }: { company: Company }) {
  const { storeId } = Route.useParams()

  if (company.ancestors.length === 0) return null

  return (
    <span className="flex flex-wrap items-center gap-1">
      {company.ancestors.map((ancestor, index) => (
        <span key={ancestor.id} className="flex items-center gap-1">
          {index > 0 && <span>/</span>}
          <Link
            to={'/$storeId/companies/$companyId' as string}
            params={{ storeId, companyId: ancestor.id }}
            className="no-underline transition-colors hover:text-link"
          >
            {ancestor.name}
          </Link>
        </span>
      ))}
    </span>
  )
}

function CompanyProfileCard({ company, canEdit }: { company: Company; canEdit: boolean }) {
  const { t } = useTranslation()
  const updateMutation = useUpdateCompany(company.id)

  const form = useForm<CompanyFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(companyFormSchema) as any,
    defaultValues: COMPANY_DEFAULTS,
  })

  useEffect(() => {
    form.reset({ name: company.name, po_number_required: company.po_number_required ?? false })
  }, [company, form])

  async function onSubmit(values: CompanyFormValues) {
    try {
      await updateMutation.mutateAsync(companyValuesToParams(values))
      form.reset(values)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  const { errors } = form.formState

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.companies.detail.profile')}</CardTitle>
      </CardHeader>
      <CardContent>
        <FieldGroup>
          {errors.root?.message && (
            <p className="text-destructive text-base" role="alert">
              {errors.root.message}
            </p>
          )}
          <Field>
            <FieldLabel htmlFor="company-name">{t('admin.fields.name.label')}</FieldLabel>
            <Input
              id="company-name"
              disabled={!canEdit}
              aria-invalid={!!errors.name || undefined}
              {...form.register('name')}
            />
            <FieldError errors={[errors.name]} />
          </Field>
          {/* Hung on the company because it describes this buyer's own
              procurement process, not the merchant's agreement with them. */}
          <Field orientation="horizontal">
            <Controller
              control={form.control}
              name="po_number_required"
              render={({ field }) => (
                <Switch
                  id="company-po-number-required"
                  disabled={!canEdit}
                  checked={field.value}
                  onCheckedChange={field.onChange}
                />
              )}
            />
            <FieldContent>
              <FieldLabel htmlFor="company-po-number-required">
                {t('admin.fields.company.po_number_required.label')}
              </FieldLabel>
              <FieldDescription>
                {t('admin.fields.company.po_number_required.help')}
              </FieldDescription>
            </FieldContent>
          </Field>
          {canEdit && (
            <div className="flex justify-end">
              {/* This card sits inside a page that is not itself a form, but
                  keep it a button so nesting never becomes a problem. */}
              <Button
                type="button"
                size="sm"
                disabled={form.formState.isSubmitting || !form.formState.isDirty}
                onClick={form.handleSubmit(onSubmit)}
              >
                {form.formState.isSubmitting ? t('admin.actions.saving') : t('admin.actions.save')}
              </Button>
            </div>
          )}
        </FieldGroup>
      </CardContent>
    </Card>
  )
}

/** Where a division's registrations live: on its legal entity, one click away. */
function DivisionTaxPointerCard({ legalEntity }: { legalEntity?: { id: string; name: string } }) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.tax_identifiers.title')}</CardTitle>
      </CardHeader>
      <CardContent>
        <p className="text-muted-foreground text-base">
          {t('admin.companies.detail.division_tax_pointer')}{' '}
          {legalEntity && (
            <Link
              to={'/$storeId/companies/$companyId' as string}
              params={{ storeId, companyId: legalEntity.id }}
              className="font-medium text-foreground no-underline transition-colors hover:text-link"
            >
              {legalEntity.name}
            </Link>
          )}
        </p>
      </CardContent>
    </Card>
  )
}

function CompanyTaxIdentifiersCard({
  companyId,
  canEdit,
}: {
  companyId: string
  canEdit: boolean
}) {
  const { data, isLoading } = useCompanyTaxIdentifiers(companyId)
  const createMutation = useCreateCompanyTaxIdentifier(companyId)
  const updateMutation = useUpdateCompanyTaxIdentifier(companyId)
  const deleteMutation = useDeleteCompanyTaxIdentifier(companyId)
  const validateMutation = useValidateCompanyTaxIdentifier(companyId)

  return (
    <TaxIdentifiersCard
      identifiers={data?.data ?? []}
      isLoading={isLoading}
      canEdit={canEdit}
      mutations={{
        create: (params) => createMutation.mutateAsync(params),
        update: (id, params) => updateMutation.mutateAsync({ id, params }),
        remove: (id) => deleteMutation.mutateAsync(id),
        validate: (id) => validateMutation.mutateAsync(id),
        isValidating: validateMutation.isPending,
      }}
    />
  )
}

function SubUnitsCard({ company, canEdit }: { company: Company; canEdit: boolean }) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const [page, setPage] = useState(1)
  const { data, isLoading } = useCompanyChildren(company.id, page)
  const [addOpen, setAddOpen] = useState(false)

  const children = data?.data ?? []
  const meta = data?.meta

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="teal">
          <Building2Icon />
          {t('admin.companies.sub_units.title')}
          {meta?.count ? <Badge variant="outline">{meta.count}</Badge> : null}
        </SectionTitle>
        {canEdit && (
          <SectionActions>
            <Button size="sm" variant="outline" onClick={() => setAddOpen(true)}>
              <PlusIcon className="size-4" />
              {t('admin.companies.sub_units.add_cta')}
            </Button>
          </SectionActions>
        )}
      </SectionHeader>

      <Card>
        {isLoading || children.length === 0 ? (
          <CardContent>
            {isLoading ? (
              <p className="text-muted-foreground text-base">{t('admin.common.loading')}</p>
            ) : (
              <Empty className="p-4">
                <EmptyHeader>
                  <EmptyMedia variant="icon">
                    <Building2Icon />
                  </EmptyMedia>
                  <EmptyTitle>{t('admin.companies.sub_units.empty')}</EmptyTitle>
                </EmptyHeader>
              </Empty>
            )}
          </CardContent>
        ) : (
          <>
            <Table roundedTop>
              <TableHeader>
                <TableRow>
                  <TableHead>{t('admin.fields.name.label')}</TableHead>
                  <TableHead className="text-right">
                    {t('admin.company_memberships.title')}
                  </TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {children.map((child) => (
                  <TableRow key={child.id}>
                    <TableCell>
                      <Link
                        to={'/$storeId/companies/$companyId' as string}
                        params={{ storeId, companyId: child.id }}
                        className="flex min-w-0 items-center gap-2 rounded-md text-foreground no-underline outline-none focus-visible:shadow-field-focus"
                      >
                        <span className="truncate font-medium text-base">{child.name}</span>
                        <CompanyKindBadge kind={child.kind} />
                      </Link>
                    </TableCell>
                    <TableCell className="text-right text-muted-foreground tabular-nums">
                      {child.members_count}
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
            {meta && meta.pages > 1 && <Pagination inset meta={meta} onPageChange={setPage} />}
          </>
        )}
      </Card>

      {addOpen && <AddSubUnitDialog parent={company} open onOpenChange={setAddOpen} />}
    </Section>
  )
}

function AddSubUnitDialog({
  parent,
  open,
  onOpenChange,
}: {
  parent: Company
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const createMutation = useCreateCompany()

  const form = useForm<CompanyChildFormValues>({
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    resolver: zodResolver(companyChildFormSchema) as any,
    defaultValues: COMPANY_CHILD_DEFAULTS,
  })

  const kindOptions = COMPANY_KINDS.map((kind) => ({
    value: kind,
    label:
      kind === 'company' ? t('admin.companies.kind.company') : t('admin.companies.kind.division'),
  }))

  async function onSubmit(values: CompanyChildFormValues) {
    try {
      await createMutation.mutateAsync({ ...values, parent_id: parent.id })
      form.reset(COMPANY_CHILD_DEFAULTS)
      onOpenChange(false)
    } catch (err) {
      if (!mapSpreeErrorsToForm(err, form.setError)) throw err
    }
  }

  const { errors } = form.formState

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>
            {t('admin.companies.sub_units.add_title', { name: parent.name })}
          </DialogTitle>
          <DialogDescription>{t('admin.companies.sub_units.add_description')}</DialogDescription>
        </DialogHeader>
        <DialogBody>
          <FieldGroup>
            {errors.root?.message && (
              <p className="text-destructive text-base" role="alert">
                {errors.root.message}
              </p>
            )}
            <Field>
              <FieldLabel htmlFor="sub-unit-name">{t('admin.fields.name.label')}</FieldLabel>
              <Input
                id="sub-unit-name"
                autoFocus
                aria-invalid={!!errors.name || undefined}
                {...form.register('name')}
              />
              <FieldError errors={[errors.name]} />
            </Field>
            <Field>
              <FieldLabel htmlFor="sub-unit-kind">
                {t('admin.fields.company.kind.label')}
              </FieldLabel>
              <Controller
                control={form.control}
                name="kind"
                render={({ field }) => (
                  <Select
                    items={kindOptions}
                    value={field.value}
                    onValueChange={(value) => field.onChange(value)}
                  >
                    <SelectTrigger id="sub-unit-kind">
                      <SelectValue />
                    </SelectTrigger>
                    <SelectContent>
                      {kindOptions.map((option) => (
                        <SelectItem key={option.value} value={option.value}>
                          {option.label}
                        </SelectItem>
                      ))}
                    </SelectContent>
                  </Select>
                )}
              />
              <FieldDescription>{t('admin.fields.company.kind.help')}</FieldDescription>
            </Field>
          </FieldGroup>
        </DialogBody>
        <DialogFooter>
          <Button
            type="button"
            variant="outline"
            onClick={() => onOpenChange(false)}
            disabled={form.formState.isSubmitting}
          >
            {t('admin.actions.cancel')}
          </Button>
          <Button
            type="button"
            disabled={form.formState.isSubmitting}
            onClick={form.handleSubmit(onSubmit)}
          >
            {form.formState.isSubmitting ? t('admin.actions.creating') : t('admin.actions.create')}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

function AddressBookCard({ company, canEdit }: { company: Company; canEdit: boolean }) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const [page, setPage] = useState(1)
  const { data, isLoading } = useCompanyAddresses(company.id, page)
  const deleteMutation = useDeleteCompanyAddress(company.id)
  const updateMutation = useUpdateCompanyAddress(company.id)
  const [editing, setEditing] = useState<Address | 'new' | null>(null)

  // The node points at one address per kind, so promoting simply moves the
  // pointer — nothing to demote.
  function setDefault(id: string, kind: 'billing' | 'shipping') {
    return updateMutation.mutate({
      id,
      params: { [kind === 'billing' ? 'default_billing' : 'default_shipping']: true },
    })
  }

  const entries = data?.data ?? []
  const meta = data?.meta

  async function handleRemove(entry: Address) {
    const ok = await confirm({
      title: t('admin.company_addresses.remove_confirm.title'),
      message: t('admin.company_addresses.remove_confirm.message', {
        label: entry.label || entry.address1 || '',
      }),
      variant: 'destructive',
      confirmLabel: t('admin.actions.delete'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(entry.id).catch(() => undefined)
  }

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="teal">
          <MapPinIcon />
          {t('admin.company_addresses.title')}
          {meta?.count ? <Badge variant="outline">{meta.count}</Badge> : null}
        </SectionTitle>
        {canEdit && (
          <SectionActions>
            <Button size="sm" variant="outline" onClick={() => setEditing('new')}>
              <PlusIcon className="size-4" />
              {t('admin.company_addresses.add_cta')}
            </Button>
          </SectionActions>
        )}
      </SectionHeader>

      <Card>
        {isLoading || entries.length === 0 ? (
          <CardContent>
            {isLoading ? (
              <p className="text-muted-foreground text-base">{t('admin.common.loading')}</p>
            ) : (
              <Empty className="p-4">
                <EmptyHeader>
                  <EmptyMedia variant="icon">
                    <MapPinIcon />
                  </EmptyMedia>
                  <EmptyTitle>{t('admin.company_addresses.empty')}</EmptyTitle>
                </EmptyHeader>
              </Empty>
            )}
          </CardContent>
        ) : (
          <>
            <AddressBookTable>
              {entries.map((entry) => (
                <AddressBookTableRow
                  key={entry.id}
                  address={entry}
                  canEdit={canEdit}
                  inheritedFrom={
                    entry.owner && entry.owner.id !== company.id ? (entry.owner.name ?? '') : null
                  }
                  onEdit={() => setEditing(entry)}
                  onSetDefaultBilling={() => setDefault(entry.id, 'billing')}
                  onSetDefaultShipping={() => setDefault(entry.id, 'shipping')}
                  onRemove={() => handleRemove(entry)}
                />
              ))}
            </AddressBookTable>
            {meta && meta.pages > 1 && <Pagination inset meta={meta} onPageChange={setPage} />}
          </>
        )}
      </Card>

      {editing && (
        <CompanyAddressSheet
          companyId={company.id}
          companyName={company.name}
          entry={editing === 'new' ? undefined : editing}
          open
          onOpenChange={(open) => !open && setEditing(null)}
        />
      )}
    </Section>
  )
}

function MembersCard({ company, canEdit }: { company: Company; canEdit: boolean }) {
  const { t } = useTranslation()
  const { storeId } = Route.useParams()
  const confirm = useConfirm()
  const [page, setPage] = useState(1)
  const { data, isLoading } = useCompanyMemberships(company.id, page)
  const deleteMutation = useDeleteCompanyMembership(company.id)
  const [addOpen, setAddOpen] = useState(false)
  const [changingRole, setChangingRole] = useState<CompanyMembership | null>(null)

  const memberships = data?.data ?? []
  const meta = data?.meta
  // Only knowable on a top-level company with every member on this page: a
  // division's members are also managed by the Admins of the companies above.
  const allLoaded = !company.parent_id && !isLoading && (meta?.pages ?? 1) <= 1
  const managers = memberships.filter((membership) => managesMembers(membership.role))
  const isLastManager = (membership: CompanyMembership) =>
    allLoaded && managers.length === 1 && managers[0].id === membership.id

  async function handleRemove(membership: CompanyMembership) {
    const email = membership.email ?? membership.customer_id
    const ok = await confirm({
      title: isLastManager(membership)
        ? t('admin.company_memberships.last_manager_confirm.title')
        : t('admin.company_memberships.remove_confirm.title'),
      message: isLastManager(membership)
        ? t('admin.company_memberships.last_manager_confirm.message', { email })
        : t('admin.company_memberships.remove_confirm.message', { email }),
      variant: 'destructive',
      confirmLabel: t('admin.company_memberships.remove_action'),
    })
    if (!ok) return
    await deleteMutation.mutateAsync(membership.id).catch(() => undefined)
  }

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="teal">
          <UsersIcon />
          {t('admin.company_memberships.title')}
          {meta?.count ? <Badge variant="outline">{meta.count}</Badge> : null}
        </SectionTitle>
        {canEdit && (
          <SectionActions>
            <Button size="sm" variant="outline" onClick={() => setAddOpen(true)}>
              <PlusIcon className="size-4" />
              {t('admin.company_memberships.add_cta')}
            </Button>
          </SectionActions>
        )}
      </SectionHeader>

      {allLoaded && memberships.length > 0 && managers.length === 0 && (
        <Alert variant="info">
          <InfoIcon />
          <AlertDescription>{t('admin.company_memberships.no_manager_notice')}</AlertDescription>
        </Alert>
      )}

      {/* One card: the members as a table, then any pending invitations. */}
      <Card>
        {isLoading || memberships.length === 0 ? (
          <CardContent>
            {isLoading ? (
              <p className="text-muted-foreground text-base">{t('admin.common.loading')}</p>
            ) : (
              <Empty className="p-4">
                <EmptyHeader>
                  <EmptyMedia variant="icon">
                    <UsersIcon />
                  </EmptyMedia>
                  <EmptyTitle>{t('admin.company_memberships.empty')}</EmptyTitle>
                </EmptyHeader>
              </Empty>
            )}
          </CardContent>
        ) : (
          <>
            <Table roundedTop>
              <TableHeader>
                <TableRow>
                  <TableHead>{t('admin.company_memberships.columns.member')}</TableHead>
                  <TableHead>{t('admin.company_memberships.columns.role')}</TableHead>
                  {canEdit && <TableHead className="w-10" />}
                </TableRow>
              </TableHeader>
              <TableBody>
                {memberships.map((membership) => (
                  <TableRow key={membership.id}>
                    <TableCell>
                      <CustomerIdentity
                        customer={membership.customer}
                        email={membership.email}
                        linkTo={{ storeId, customerId: membership.customer_id }}
                      />
                      <Slot
                        name="company_membership.row_meta"
                        context={{ membership, companyId: company.id, canEdit }}
                      />
                    </TableCell>
                    <TableCell>
                      <CompanyRoleBadge role={membership.role} />
                    </TableCell>
                    {canEdit && (
                      <TableCell className="w-10 text-right">
                        <DropdownMenu>
                          <DropdownMenuTrigger asChild>
                            <Button variant="ghost" size="icon-xs">
                              <EllipsisVerticalIcon className="size-4" />
                              <span className="sr-only">{t('admin.actions.actions_menu')}</span>
                            </Button>
                          </DropdownMenuTrigger>
                          <DropdownMenuContent align="end">
                            {/* Above the destructive item, so "change role"
                                never sits next to "remove member". */}
                            <DropdownMenuItem onClick={() => setChangingRole(membership)}>
                              <UserPenIcon className="size-4" />
                              {t('admin.company_memberships.change_role_action')}
                            </DropdownMenuItem>
                            <Slot
                              name="company_membership.row_actions"
                              context={{ membership, companyId: company.id }}
                            />
                            <DropdownMenuItem
                              variant="destructive"
                              onClick={() => handleRemove(membership)}
                            >
                              <TrashIcon className="size-4" />
                              {t('admin.company_memberships.remove_action')}
                            </DropdownMenuItem>
                          </DropdownMenuContent>
                        </DropdownMenu>
                      </TableCell>
                    )}
                  </TableRow>
                ))}
              </TableBody>
            </Table>
            {meta && meta.pages > 1 && <Pagination inset meta={meta} onPageChange={setPage} />}
          </>
        )}
        <PendingInvitations company={company} canEdit={canEdit} />
      </Card>

      {addOpen && <AddMemberDialog companyId={company.id} open onOpenChange={setAddOpen} />}
      {changingRole && (
        <ChangeRoleDialog
          companyId={company.id}
          membership={changingRole}
          isLastManager={isLastManager(changingRole)}
          onOpenChange={(open) => !open && setChangingRole(null)}
        />
      )}
    </Section>
  )
}

// Access is decided by keys, never by a role's name.
const MANAGE_MEMBERS_KEY = 'write_company_members'

function managesMembers(role: CompanyRole | null | undefined) {
  return !!role?.permissions.includes(MANAGE_MEMBERS_KEY)
}

/** The translated name of a seeded role (`admin`, `buyer`); any other role's own name. */
function useCompanyRoleLabel() {
  const { t } = useTranslation()
  return (role: CompanyRole) =>
    t(`admin.company_roles.names.${role.name}`, { defaultValue: role.name })
}

function CompanyRoleBadge({ role }: { role: CompanyRole | null | undefined }) {
  const roleLabel = useCompanyRoleLabel()
  if (!role) return null

  return <Badge variant="outline">{roleLabel(role)}</Badge>
}

function CompanyRoleSelect({
  id,
  companyId,
  value,
  onChange,
}: {
  id: string
  companyId: string
  value: string | undefined
  onChange: (roleId: string) => void
}) {
  const { t } = useTranslation()
  const roleLabel = useCompanyRoleLabel()
  const { data: roles = [], isError, refetch } = useCompanyRoles(companyId)
  const items = roles.map((role) => ({ value: role.id, label: roleLabel(role) }))

  if (isError) {
    return (
      <Alert variant="destructive" className="has-data-[slot=alert-action]:pr-28">
        <CircleAlertIcon />
        <AlertDescription>{t('admin.company_roles.load_failed')}</AlertDescription>
        <AlertAction>
          <Button type="button" variant="outline" size="sm" onClick={() => refetch()}>
            {t('admin.common.retry')}
          </Button>
        </AlertAction>
      </Alert>
    )
  }

  return (
    <Select items={items} value={value ?? null} onValueChange={(next) => next && onChange(next)}>
      <SelectTrigger id={id}>
        <SelectValue />
      </SelectTrigger>
      <SelectContent>
        {items.map((item) => (
          <SelectItem key={item.value} value={item.value}>
            {item.label}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  )
}

function ChangeRoleDialog({
  companyId,
  membership,
  isLastManager,
  onOpenChange,
}: {
  companyId: string
  membership: CompanyMembership
  isLastManager: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const updateMutation = useUpdateCompanyMembershipRole(companyId)
  const { data: roles = [] } = useCompanyRoles(companyId)
  const [roleId, setRoleId] = useState(membership.role_id)
  const demotesLastManager =
    isLastManager && !managesMembers(roles.find((role) => role.id === roleId))

  async function handleSubmit() {
    await updateMutation
      .mutateAsync({ id: membership.id, roleId })
      .then(() => onOpenChange(false))
      .catch(() => undefined)
  }

  return (
    <Dialog open onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.company_memberships.change_role_title')}</DialogTitle>
          <DialogDescription>
            {t('admin.company_memberships.change_role_description', {
              email: membership.email ?? membership.customer_id,
            })}
          </DialogDescription>
        </DialogHeader>
        <DialogBody>
          <FieldGroup>
            <Field>
              <FieldLabel htmlFor="member-role">
                {t('admin.fields.company_membership.role_id.label')}
              </FieldLabel>
              <CompanyRoleSelect
                id="member-role"
                companyId={companyId}
                value={roleId}
                onChange={setRoleId}
              />
              <FieldDescription>
                {t('admin.fields.company_membership.role_id.help')}
              </FieldDescription>
            </Field>
            {demotesLastManager && (
              <Alert variant="warning">
                <InfoIcon />
                <AlertDescription>
                  {t('admin.company_memberships.last_manager_warning')}
                </AlertDescription>
              </Alert>
            )}
          </FieldGroup>
        </DialogBody>
        <DialogFooter>
          <Button
            type="button"
            variant="outline"
            onClick={() => onOpenChange(false)}
            disabled={updateMutation.isPending}
          >
            {t('admin.actions.cancel')}
          </Button>
          <Button
            type="button"
            disabled={updateMutation.isPending || roleId === membership.role_id}
            onClick={handleSubmit}
          >
            {updateMutation.isPending ? t('admin.actions.saving') : t('admin.actions.save')}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}

function PendingInvitations({ company, canEdit }: { company: Company; canEdit: boolean }) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const [page, setPage] = useState(1)
  const { data } = useCompanyInvitations(company.id, page)
  const revokeMutation = useRevokeCompanyInvitation(company.id)

  // The endpoint returns pending invitations only, so the count and pages
  // describe the same set the panel renders.
  const pending = data?.data ?? []
  const meta = data?.meta

  if (pending.length === 0) return null

  async function handleRevoke(invitation: CompanyInvitation) {
    const ok = await confirm({
      title: t('admin.company_invitations.revoke_confirm.title'),
      message: t('admin.company_invitations.revoke_confirm.message', { email: invitation.email }),
      variant: 'destructive',
      confirmLabel: t('admin.company_invitations.revoke_action'),
    })
    if (!ok) return
    await revokeMutation.mutateAsync(invitation.id).catch(() => undefined)
  }

  return (
    <div className="border-border-subtle border-t">
      <p className="px-5 pt-3.5 pb-1 font-medium text-muted-foreground text-xs">
        {t('admin.company_invitations.pending_title')}
      </p>
      <Table>
        <TableBody>
          {pending.map((invitation) => (
            <TableRow key={invitation.id}>
              <TableCell>
                <CustomerIdentity email={invitation.email} />
              </TableCell>
              <TableCell className="w-px whitespace-nowrap text-right">
                <span className="inline-flex items-center gap-2">
                  <Badge variant="secondary">{t('admin.company_invitations.status.pending')}</Badge>
                  {canEdit && (
                    <Button
                      variant="destructive-ghost"
                      size="icon-xs"
                      onClick={() => handleRevoke(invitation)}
                      aria-label={t('admin.company_invitations.revoke_action')}
                    >
                      <TrashIcon className="size-4" />
                    </Button>
                  )}
                </span>
              </TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
      {meta && meta.pages > 1 && <Pagination inset meta={meta} onPageChange={setPage} />}
    </div>
  )
}

function AddMemberDialog({
  companyId,
  open,
  onOpenChange,
}: {
  companyId: string
  open: boolean
  onOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  const addMutation = useAddCompanyMember(companyId)
  // An existing customer, who joins straight away, or an email to invite.
  const [customer, setCustomer] = useState<Customer | null>(null)
  const [email, setEmail] = useState('')
  // Buyer until staff choose another: a member always has a role.
  const { data: roles = [] } = useCompanyRoles(companyId)
  const [chosenRoleId, setChosenRoleId] = useState<string>()
  const roleId = chosenRoleId ?? roles.find((role) => role.name === 'buyer')?.id
  // Written by whatever the `company_membership.form_fields` slot renders;
  // merged into the create payload untouched, so core never needs to know
  // which fields a plugin owns.
  const [extraParams, setExtraParams] = useState<Record<string, unknown>>({})
  const serverErrors = useServerErrors()
  const { errors } = serverErrors
  const customerError = errors.customer_id ?? errors.customer
  const emailError = errors.email ?? errors.customer_email
  const roleError = errors.role_id ?? errors.role
  // A field from a plugin, or a refusal of the whole record.
  const summary = serverErrors.offscreenSummary([
    'customer_id',
    'customer',
    'email',
    'customer_email',
    'role_id',
    'role',
  ])

  async function handleSubmit() {
    if (!customer && !email) return
    await addMutation
      .mutateAsync({
        role_id: roleId,
        ...extraParams,
        ...(customer ? { customer_id: customer.id } : { customer_email: email }),
      })
      .then(() => onOpenChange(false))
      .catch(serverErrors.capture)
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>{t('admin.company_memberships.add_title')}</DialogTitle>
          <DialogDescription>{t('admin.company_memberships.dialog_description')}</DialogDescription>
        </DialogHeader>
        <DialogBody>
          <FieldGroup>
            {summary && (
              <p className="text-base text-destructive" role="alert">
                {summary}
              </p>
            )}
            <Field>
              <FieldLabel htmlFor="member-customer">
                {t('admin.fields.customer_id.label')}
              </FieldLabel>
              <CustomerCombobox
                queryKey="company-member-customer"
                id="member-customer"
                allowCreate={false}
                value={customer?.id}
                onChange={(_id, record) => {
                  setCustomer(record)
                  if (record) setEmail('')
                  serverErrors.reset()
                }}
              />
              <FieldError>{customerError}</FieldError>
            </Field>
            <Field>
              <FieldLabel htmlFor="member-email">
                {t('admin.fields.company_membership.email.label')}
              </FieldLabel>
              <Input
                id="member-email"
                type="email"
                placeholder={t('admin.fields.company_membership.email.placeholder')}
                value={email}
                onChange={(event) => {
                  setEmail(event.target.value)
                  if (event.target.value) setCustomer(null)
                  serverErrors.reset()
                }}
                aria-invalid={!!emailError || undefined}
              />
              <FieldError>{emailError}</FieldError>
              <FieldDescription>{t('admin.fields.company_membership.email.help')}</FieldDescription>
            </Field>

            <Field>
              <FieldLabel htmlFor="member-new-role">
                {t('admin.fields.company_membership.role_id.label')}
              </FieldLabel>
              <CompanyRoleSelect
                id="member-new-role"
                companyId={companyId}
                value={roleId}
                onChange={setChosenRoleId}
              />
              <FieldError>{roleError}</FieldError>
              <FieldDescription>
                {t('admin.fields.company_membership.role_id.help')}
              </FieldDescription>
            </Field>

            <Slot
              name="company_membership.form_fields"
              context={{ companyId, onChange: setExtraParams }}
            />
          </FieldGroup>
        </DialogBody>
        <DialogFooter>
          <Button
            type="button"
            variant="outline"
            onClick={() => onOpenChange(false)}
            disabled={addMutation.isPending}
          >
            {t('admin.actions.cancel')}
          </Button>
          <Button
            type="button"
            disabled={addMutation.isPending || (!customer && !email) || !roleId}
            onClick={handleSubmit}
          >
            {addMutation.isPending ? t('admin.actions.saving') : t('admin.actions.add')}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  )
}
