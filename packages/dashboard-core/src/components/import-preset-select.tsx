import {
  Field,
  FieldLabel,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'
import { useImportPresets } from '../hooks/use-import'
import { importTypeLabel } from '../lib/import-types'

const NO_PRESET = '__no_preset__'

/**
 * The "File format" picker: Spree's own columns, or a platform export such
 * as Shopify's. Renders nothing when the import type has no presets.
 */
export function ImportPresetSelect({
  type,
  value,
  onChange,
  disabled,
}: {
  type: string
  /** The preset key, or empty for Spree's own columns. */
  value: string | null | undefined
  onChange: (value: string) => void
  disabled?: boolean
}) {
  const { t } = useTranslation()
  const { data: presets } = useImportPresets(type)
  const presetList = presets?.data ?? []
  if (presetList.length === 0) return null

  const items = [
    { value: NO_PRESET, label: t('admin.imports.preset.none') },
    ...presetList.map((preset) => ({
      value: preset.key,
      label: t('admin.imports.preset.export', {
        preset: preset.label,
        type: importTypeLabel(type).toLowerCase(),
      }),
    })),
  ]

  return (
    <Field>
      <FieldLabel htmlFor="import-preset">{t('admin.imports.preset.label')}</FieldLabel>
      <Select
        items={items}
        value={value || NO_PRESET}
        disabled={disabled}
        onValueChange={(next) => onChange(next === NO_PRESET ? '' : (next as string))}
      >
        <SelectTrigger id="import-preset" className="w-full sm:w-80">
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
    </Field>
  )
}
