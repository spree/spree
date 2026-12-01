import type { TaxProviderNotice } from '@spree/admin-sdk'
import {
  Alert,
  AlertDescription,
  AlertTitle,
  Field,
  FieldDescription,
  FieldLabel,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@spree/dashboard-ui'
import { TriangleAlertIcon } from '@spree/dashboard-ui/icons'
import { Controller, type UseFormReturn } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { useTaxProviders } from '../../hooks/use-tax-rates'

/** Any form whose values carry a `tax_provider` string. */
interface TaxProviderFormShape {
  tax_provider?: string
}

/**
 * Picks the tax engine for a market, and — the reason this endpoint exists —
 * shows what the chosen engine cannot do. A merchant selling into US states
 * should be told at configuration time that the built-in engine has no local
 * tax data, rather than discovering it from a tax bill.
 */
export function TaxProviderField<T extends TaxProviderFormShape>({
  form,
}: {
  form: UseFormReturn<T>
}) {
  const { t } = useTranslation()
  const { data } = useTaxProviders({ fresh: true })
  const providers = data?.data ?? []

  const defaultProvider = providers.find((provider) => provider.default)
  const defaultLabel = defaultProvider
    ? t('admin.tax_providers.use_default_named', { name: defaultProvider.name })
    : t('admin.tax_providers.use_default')

  return (
    <Controller
      // The cast is the standard react-hook-form generic dance: the shape
      // guarantees the key exists, but Path<T> can't see that.
      name={'tax_provider' as never}
      control={form.control}
      render={({ field }) => {
        const selectedId = (field.value as string) || ''
        const selected = providers.find((provider) => provider.id === selectedId)
        // An unselected market runs on the installation default, so that is
        // whose limits apply.
        const effective = selected ?? defaultProvider
        const unsupported = effective?.unsupported_capabilities ?? []
        const setupIssues = effective?.setup_issues ?? []

        return (
          <Field>
            <FieldLabel htmlFor="market-tax-provider">
              {t('admin.fields.market.tax_provider.label')}
            </FieldLabel>
            <Select
              value={selectedId || 'default'}
              onValueChange={(value) => field.onChange(value === 'default' ? '' : value)}
            >
              <SelectTrigger id="market-tax-provider">
                <SelectValue>
                  {(value) =>
                    !value || value === 'default'
                      ? defaultLabel
                      : (providers.find((provider) => provider.id === value)?.name ??
                        (value as string))
                  }
                </SelectValue>
              </SelectTrigger>
              <SelectContent>
                <SelectItem value="default">{defaultLabel}</SelectItem>
                {providers.map((provider) => (
                  <SelectItem key={provider.id} value={provider.id} disabled={!provider.available}>
                    {provider.available
                      ? provider.name
                      : t('admin.tax_providers.unavailable_option', { name: provider.name })}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
            <FieldDescription>{t('admin.fields.market.tax_provider.help')}</FieldDescription>

            <NoticeAlert
              title={t('admin.tax_providers.limitations_title', { name: effective?.name ?? '' })}
              notices={unsupported}
            />
            <NoticeAlert
              title={t('admin.tax_providers.setup_issues_title', { name: effective?.name ?? '' })}
              notices={setupIssues}
            />
          </Field>
        )
      }}
    />
  )
}

/** A warning listing what the chosen engine reports; nothing when it reports nothing. */
function NoticeAlert({ title, notices }: { title: string; notices: TaxProviderNotice[] }) {
  if (notices.length === 0) return null

  return (
    <Alert variant="warning" className="mt-1">
      <TriangleAlertIcon />
      <AlertTitle>{title}</AlertTitle>
      <AlertDescription>
        <ul className="flex list-disc flex-col gap-1 pl-4">
          {notices.map((notice) => (
            <li key={notice.key}>
              <HighlightedLabel label={notice.label} highlights={notice.highlights} />
              {notice.description ? ` — ${notice.description}` : ''}
            </li>
          ))}
        </ul>
      </AlertDescription>
    </Alert>
  )
}

/** Each highlight's first occurrence in bold, so a name that is also a word of the sentence stays plain there. */
function HighlightedLabel({ label, highlights }: { label: string; highlights?: string[] }) {
  // Longest first, so one name inside another stays whole.
  const parts = [...new Set(highlights?.filter(Boolean) ?? [])].sort((a, b) => b.length - a.length)
  if (parts.length === 0) return label

  const pattern = new RegExp(`(${parts.map(escapeRegExp).join('|')})`)
  const bolded = new Set<string>()
  let offset = 0
  return label.split(pattern).map((piece) => {
    const start = offset
    offset += piece.length
    if (!parts.includes(piece) || bolded.has(piece)) return piece

    bolded.add(piece)
    return <strong key={start}>{piece}</strong>
  })
}

function escapeRegExp(text: string) {
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
}
