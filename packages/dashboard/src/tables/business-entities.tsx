import type { BusinessEntity } from '@spree/admin-sdk'
import { defineTable } from '@spree/dashboard-core'
import { ActiveBadge, ResourceNameCell } from '@spree/dashboard-ui'
import { Building2Icon } from '@spree/dashboard-ui/icons'
import i18n from 'i18next'

// No sortable columns: the list always leads with the default entity.
defineTable<BusinessEntity>('business-entities', {
  title: i18n.t('admin.settings_nav.items.business_entities'),
  docsPath: 'settings/business-entities',
  description: i18n.t('admin.table_descriptions.business_entities'),
  searchParam: 'name_cont',
  searchPlaceholder: i18n.t('admin.business_entities.search_placeholder'),
  emptyIcon: <Building2Icon className="size-8 text-muted-foreground" />,
  emptyMessage: i18n.t('admin.business_entities.empty'),
  columns: [
    {
      key: 'name',
      label: i18n.t('admin.fields.business_entity.name.label'),
      default: true,
      render: (entity) => (
        <ResourceNameCell id={entity.id} dataAttr="data-business-entity-id" name={entity.name} />
      ),
    },
    {
      key: 'registration_number',
      label: i18n.t('admin.fields.business_entity.registration_number.label'),
      default: true,
      render: (entity) =>
        entity.registration_number ?? <span className="text-muted-foreground">—</span>,
    },
    {
      key: 'default',
      label: i18n.t('admin.fields.business_entity.default.label'),
      default: true,
      render: (entity) => (
        <ActiveBadge
          active={entity.default}
          activeLabel={i18n.t('admin.fields.business_entity.default.label')}
          dashWhenInactive
        />
      ),
    },
  ],
})
