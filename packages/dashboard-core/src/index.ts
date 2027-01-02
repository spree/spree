/// <reference path="./virtual.d.ts" />
// @spree/dashboard-core — Spree Dashboard framework.
//
// The extension API for plugin authors. Consumers import flat from this barrel:
//
//     import { useAuth, defineTable, registerSlot, nav } from '@spree/dashboard-core'
//
// Or use the focused entry points:
//
//     import { defineDashboardPlugin } from '@spree/dashboard-core/plugin'
//     import { AuthProvider } from '@spree/dashboard-core/providers/auth-provider'
//     import { useResourceMutation } from '@spree/dashboard-core/hooks/use-resource-mutation'

// Money helpers from @spree/core, offered here as before for plugin authors
export {
  currencyParts,
  fractionToPercent,
  isPositiveMoney,
  normalizeMoneyInput,
  percentOf,
  percentToFraction,
  prorateMoney,
  shiftDecimalPoint,
} from '@spree/core'
export * from './api-client'
// ---------------------------------------------------------------------------
// Admin SDK client (Vite-aware singleton; reads VITE_SPREE_API_URL at build)
// ---------------------------------------------------------------------------
export { adminClient } from './client'
export * from './components/activity-timeline'
export * from './components/actor-label'
export * from './components/address-form-dialog'
export * from './components/app-shell'
export * from './components/app-sidebar'
export * from './components/auth-shell'
export * from './components/bulk-action-bar'
export * from './components/can'
export * from './components/country-combobox'
export * from './components/country-state-fields'
export * from './components/currency-amounts-field'
export * from './components/currency-select'
export * from './components/custom-field-input'
export * from './components/export-button'
export * from './components/file-upload-field'
export * from './components/growth-badge'
export * from './components/image-upload-field'
export * from './components/import-button'
export * from './components/import-wizard-dialog'
export * from './components/invitation-acceptance'
export * from './components/invoice-kind-badge'
export * from './components/line-item-custom-fields'
export * from './components/locale-select'
export * from './components/market-combobox'
export * from './components/media-editor-dialog'
export * from './components/media-picker-dialog'
export { MediaPickerSheet, type MediaPickerSheetProps } from './components/media-picker-sheet'
export * from './components/mobile-top-bar'
export * from './components/money'
export * from './components/nav-main'
export * from './components/operations-card'
export * from './components/order-documents-card'
export * from './components/order-totals'
export * from './components/page-header'
export * from './components/page-tabs'
export * from './components/person-avatar'
export * from './components/preferences-form'
export * from './components/product-stock-summary'
export * from './components/read-row'
export * from './components/record-item'
export * from './components/record-metadata'
export * from './components/resource-combobox'
export * from './components/resource-image-field'
export * from './components/resource-multi-autocomplete'
export * from './components/resource-picker-sheet'
export * from './components/resource-table'
export * from './components/route-announcer'
export * from './components/route-error-screen'
export * from './components/section-heading'
export * from './components/settings-container'
export * from './components/settings-fields'
export * from './components/settings-section'
export * from './components/settings-sidebar'
export * from './components/sheet-top-bar'
export * from './components/sidebar-search'
export * from './components/sidebar-user'
export * from './components/skip-link'
export * from './components/slot'
export * from './components/store-date-picker'
export * from './components/store-switcher'
export * from './components/table-toolbar'
export * from './components/tag-combobox'
export * from './components/time-series-chart'
export * from './components/timezone-combobox'
export * from './components/top-bar-breadcrumbs'
// ---------------------------------------------------------------------------
// Infra hooks
// ---------------------------------------------------------------------------
export * from './hooks/use-activities'
export * from './hooks/use-auth'
export * from './hooks/use-auto-collapse-sidebar'
export * from './hooks/use-command-palette'
export * from './hooks/use-countries'
export * from './hooks/use-custom-fields'
export * from './hooks/use-display-name'
export * from './hooks/use-download'
export * from './hooks/use-export'
export * from './hooks/use-file-upload'
export * from './hooks/use-global-search'
export * from './hooks/use-host-form'
export * from './hooks/use-import'
export * from './hooks/use-money-locale'
export * from './hooks/use-order-paperwork'
export * from './hooks/use-package-types'
export * from './hooks/use-resource-mutation'
export * from './hooks/use-server-errors'
export * from './hooks/use-stock-locations'
export * from './hooks/use-switch-admin-locale'
export * from './hooks/use-table-density'
export * from './hooks/use-tracking-carrier-options'
export * from './hooks/use-visual-viewport-offset'
export * from './lib/activity-registry'
export * from './lib/cancel-order-form'
export * from './lib/create-action-registry'
// ---------------------------------------------------------------------------
// Registries — pluggable extension points (nav, route, slot, table,
// settings-nav, form fields, custom field components)
// ---------------------------------------------------------------------------
export * from './lib/currency-amounts'
export * from './lib/custom-field-components'
export * from './lib/custom-field-values'
export * from './lib/dashboard-url'
export * from './lib/date-presets'
export * from './lib/delivery-form'
export { type DeveloperInspectorEntry, isFailedEntry } from './lib/developer-inspector'
// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------
export * from './lib/docs'
export * from './lib/download'
export * from './lib/error-reporting'
export {
  exportLinkSearchSchema,
  pendingExportTenant,
  rememberPendingExport,
} from './lib/export-link'
export * from './lib/export-search-params'
export * from './lib/filters-to-ransack'
export * from './lib/form-errors'
export * from './lib/form-fields-registry'
export * from './lib/form-mappers'
export * from './lib/formatters'
export * from './lib/fulfillment-items'
// i18n side-effect import bootstraps i18next + React adapter on first import.
// Consumers that need the singleton (e.g. plugin authors calling
// `i18n.addResourceBundle`) get it via the named re-export.
export * from './lib/i18n'
export * from './lib/import-types'
export * from './lib/iso-codes'
export * from './lib/label-upload-form'
export * from './lib/nav-registry'
export * from './lib/permissions'
export * from './lib/progress'
export * from './lib/query-client'
export * from './lib/query-keys'
export * from './lib/reporting'
export * from './lib/return-receipts'
export * from './lib/return-refunds'
export * from './lib/route-registry'
export * from './lib/search-registry'
export * from './lib/settings-nav-registry'
export * from './lib/slot-registry'
export {
  installStaleBuildRecovery,
  isReloadingForNewBuild,
  isStaleBuildError,
  reloadForNewBuild,
} from './lib/stale-build'
export * from './lib/store-config'
export * from './lib/submit-on-mod-enter'
export * from './lib/table-registry'
export { ensureTimestampColumns } from './lib/timestamp-columns'
export * from './lib/type-labels'
export * from './pages/package-types'
export * from './pages/settings-index'
export * from './pages/stock-locations'
// ---------------------------------------------------------------------------
// Plugin facade — re-exported for convenience; same API as `/plugin` subpath
// ---------------------------------------------------------------------------
export * from './plugin'
export * from './products/assignable-variants'
export * from './products/digital-assets-card'
export * from './products/normalize-customs'
export * from './products/normalize-quantity'
export * from './products/product-form-cards'
export * from './products/product-form-mapping'
export * from './products/product-schema'
export * from './products/product-types'
export type { SheetSaveHandler } from './products/sheet-save-handlers'
export * from './products/use-product-form-data'
export * from './products/variants-matrix'
export * from './products/video-url'
// ---------------------------------------------------------------------------
// Providers — must be mounted by the consuming app shell
// ---------------------------------------------------------------------------
export * from './providers/auth-provider'
export {
  DeveloperInspectorProvider,
  useDeveloperInspectorEntries,
  useOptionalDeveloperInspector,
} from './providers/developer-inspector-provider'
export * from './providers/json-link-resolver-provider'
export * from './providers/permission-provider'
export * from './providers/sticky-header-provider'
export * from './providers/store-provider'
export * from './providers/tenant-provider'
export * from './schemas/package-type'
export * from './schemas/stock-location'
export * from './sellers/seller-schema'
