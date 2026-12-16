import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Field,
  FieldLabel,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Skeleton,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'
import type { PanelImportChoice } from '../api-client'
import { useOrderImportChoices } from '../hooks/use-import'

/** The value that records a provider's payments without a payment method. */
export const RECORD_ONLY = 'record_only'

const STORE_DEFAULT = '__store_default__'

/** What the merchant decides for an orders import before it starts. */
export interface OrderImportOptions {
  /** Payment provider in the file → payment method id, or `record_only`. */
  paymentGateways: Record<string, string>
  channelId: string | null
  marketId: string | null
}

/** The providers that still need a payment method, or record only. */
export function undecidedPaymentGateways(providers: string[], options: OrderImportOptions) {
  return providers.filter((provider) => !options.paymentGateways[provider])
}

/**
 * The orders import's own mapping: each payment provider the file names goes
 * to one of the store's payment methods, so old orders can be refunded from
 * Spree, or is recorded only. Optional defaults name the channel and market
 * an order gets when its row names none.
 */
export function ImportOrderOptionsCard({
  providers,
  options,
  onChange,
}: {
  providers: string[]
  options: OrderImportOptions
  onChange: (options: OrderImportOptions) => void
}) {
  const { t } = useTranslation()
  const { data: choices, isPending } = useOrderImportChoices(true)

  const methodItems = [
    { value: RECORD_ONLY, label: t('admin.imports.orders.record_only') },
    ...(choices?.paymentMethods ?? []).map((method) => ({ value: method.id, label: method.name })),
  ]

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.imports.orders.payments_title')}</CardTitle>
        <p className="text-muted-foreground text-base">
          {t('admin.imports.orders.payments_description')}
        </p>
      </CardHeader>
      <CardContent className="flex flex-col gap-6 p-0">
        {isPending ? (
          <div className="flex flex-col gap-2 px-6">
            <Skeleton className="h-8 w-full" />
            <Skeleton className="h-8 w-2/3" />
          </div>
        ) : providers.length === 0 ? (
          <p className="px-6 text-muted-foreground text-base">
            {t('admin.imports.orders.no_providers')}
          </p>
        ) : (
          <div className="overflow-x-auto">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>{t('admin.imports.orders.provider')}</TableHead>
                  <TableHead>{t('admin.imports.orders.payment_method')}</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {providers.map((provider) => (
                  <TableRow key={provider}>
                    <TableCell className="font-mono text-base">{provider}</TableCell>
                    <TableCell className="w-72">
                      <Select
                        items={methodItems}
                        value={options.paymentGateways[provider] ?? null}
                        onValueChange={(value) =>
                          onChange({
                            ...options,
                            paymentGateways: {
                              ...options.paymentGateways,
                              [provider]: value as string,
                            },
                          })
                        }
                      >
                        <SelectTrigger
                          className="w-full"
                          aria-label={t('admin.imports.orders.payment_method_for', { provider })}
                        >
                          <SelectValue placeholder={t('admin.imports.orders.choose_method')} />
                        </SelectTrigger>
                        <SelectContent>
                          {methodItems.map((item) => (
                            <SelectItem key={item.value} value={item.value}>
                              {item.label}
                            </SelectItem>
                          ))}
                        </SelectContent>
                      </Select>
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </div>
        )}

        <div className="grid gap-4 px-6 pb-6 sm:grid-cols-2">
          <DefaultPicker
            id="import-default-channel"
            label={t('admin.imports.orders.default_channel')}
            choices={choices?.channels ?? []}
            value={options.channelId}
            onChange={(channelId) => onChange({ ...options, channelId })}
          />
          <DefaultPicker
            id="import-default-market"
            label={t('admin.imports.orders.default_market')}
            choices={choices?.markets ?? []}
            value={options.marketId}
            onChange={(marketId) => onChange({ ...options, marketId })}
          />
        </div>
      </CardContent>
    </Card>
  )
}

function DefaultPicker({
  id,
  label,
  choices,
  value,
  onChange,
}: {
  id: string
  label: string
  choices: PanelImportChoice[]
  value: string | null
  onChange: (value: string | null) => void
}) {
  const { t } = useTranslation()
  const items = [
    { value: STORE_DEFAULT, label: t('admin.imports.orders.store_default') },
    ...choices.map((choice) => ({ value: choice.id, label: choice.name })),
  ]

  return (
    <Field>
      <FieldLabel htmlFor={id}>{label}</FieldLabel>
      <Select
        items={items}
        value={value ?? STORE_DEFAULT}
        onValueChange={(next) => onChange(next === STORE_DEFAULT ? null : (next as string))}
      >
        <SelectTrigger id={id} className="w-full">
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
