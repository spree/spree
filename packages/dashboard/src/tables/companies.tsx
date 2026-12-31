import type { Company } from '@spree/admin-sdk'
import { COMPANY_KINDS, COMPANY_STATUSES } from '@spree/core'
import { defineTable } from '@spree/dashboard-core'
import { RelativeTime, ResourceNameCell, StatusBadge } from '@spree/dashboard-ui'
import { Building2Icon } from '@spree/dashboard-ui/icons'
import i18n from 'i18next'
import { CompanyKindBadge } from '../components/spree/company-kind-badge'

defineTable<Company>('companies', {
  docsPath: 'customers/companies',
  title: i18n.t('admin.nav.companies'),
  description: i18n.t('admin.table_descriptions.companies'),
  searchParam: 'search',
  searchPlaceholder: i18n.t('admin.companies.search_placeholder'),
  defaultSort: { field: 'name', direction: 'asc' },
  emptyIcon: <Building2Icon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('admin.companies.empty'),
  columns: [
    {
      key: 'name',
      label: i18n.t('admin.fields.name.label'),
      sortable: true,
      default: true,
      render: (company) => (
        <ResourceNameCell
          id={company.id}
          dataAttr="data-company-id"
          name={company.name}
          // The node's place in the tree — "Acme / EMEA" — so a flat,
          // paginated list still reads hierarchically.
          secondary={
            company.ancestors.length > 0
              ? company.ancestors.map((ancestor) => ancestor.name).join(' / ')
              : undefined
          }
        />
      ),
    },
    {
      key: 'kind',
      label: i18n.t('admin.fields.company.kind.label'),
      sortable: true,
      filterable: true,
      filterType: 'enum',
      filterOptions: COMPANY_KINDS.map((kind) => ({
        value: kind,
        label: i18n.t(`admin.companies.kind.${kind}`),
      })),
      quickFilter: true,
      default: true,
      render: (company) => <CompanyKindBadge kind={company.kind} />,
    },
    {
      key: 'status',
      label: i18n.t('admin.fields.status.label'),
      sortable: true,
      filterable: true,
      filterType: 'enum',
      filterOptions: COMPANY_STATUSES.map((status) => ({
        value: status,
        label: i18n.t(`admin.companies.status.${status}`),
      })),
      quickFilter: true,
      default: true,
      render: (company) => (
        <StatusBadge
          status={company.status}
          label={i18n.t(`admin.companies.status.${company.status}`)}
        />
      ),
    },
    {
      key: 'with_certificates_awaiting_review',
      label: i18n.t('admin.tax_exemption_certificates.to_review.label'),
      ransackAttribute: 'with_certificates_awaiting_review',
      ransackScope: true,
      filterable: true,
      filterType: 'boolean',
      booleanLabels: {
        true: i18n.t('admin.tax_exemption_certificates.to_review.true'),
        false: i18n.t('admin.tax_exemption_certificates.to_review.false'),
      },
      displayable: false,
    },
    {
      key: 'members_count',
      label: i18n.t('admin.companies.members_column'),
      default: true,
      render: (company) => company.members_count,
    },
    {
      key: 'children_count',
      label: i18n.t('admin.companies.sub_units.title'),
      default: true,
      render: (company) => company.children_count,
    },
    {
      key: 'created_at',
      label: i18n.t('admin.fields.created_at.label'),
      sortable: true,
      default: true,
      render: (company) => <RelativeTime iso={company.created_at} />,
    },
  ],
})
