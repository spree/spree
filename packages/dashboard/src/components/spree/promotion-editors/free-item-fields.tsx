import type { Variant } from '@spree/admin-sdk'
import {
  adminClient,
  formatPrice,
  RecordItem,
  RecordItems,
  ResourceCombobox,
} from '@spree/dashboard-core'
import { Button, Field, FieldError, FieldGroup, FieldLabel, Input } from '@spree/dashboard-ui'
import { TrashIcon } from '@spree/dashboard-ui/icons'
import { useQuery } from '@tanstack/react-query'
import { useRef } from 'react'
import { useTranslation } from 'react-i18next'
import { VARIANT_SEARCH_MIN_LENGTH } from '../../../lib/variant-search'
import type { PromotionActionLineItemParams } from './types'

/** The products a promotion adds to the cart, and how many of each. */
export function FreeItemFields({
  items,
  error,
  onChange,
}: {
  items: PromotionActionLineItemParams[]
  error?: { message?: string }
  onChange: (next: PromotionActionLineItemParams[]) => void
}) {
  const { t } = useTranslation()
  const variantById = useRef(new Map<string, Variant>())

  // A saved promotion names its variants by id only.
  const unknownIds = items
    .map((item) => item.variant_id)
    .filter((id) => !variantById.current.has(id))
  const { data: loadedVariants = [] } = useQuery({
    queryKey: ['promotion-create-line-items-variants', unknownIds],
    queryFn: async () => {
      const variants = await Promise.all(
        unknownIds.map((id) => adminClient.variants.get(id).catch(() => null)),
      )
      return variants.filter((variant) => variant !== null)
    },
    enabled: unknownIds.length > 0,
    staleTime: Number.POSITIVE_INFINITY,
  })
  for (const variant of loadedVariants) variantById.current.set(variant.id, variant)

  function addVariant(id: string) {
    const existing = items.find((item) => item.variant_id === id)
    if (existing) setQuantity(id, existing.quantity + 1)
    else onChange([...items, { variant_id: id, quantity: 1 }])
  }

  function setQuantity(id: string, quantity: number) {
    const next = Number.isFinite(quantity) && quantity > 0 ? Math.floor(quantity) : 1
    onChange(items.map((item) => (item.variant_id === id ? { ...item, quantity: next } : item)))
  }

  return (
    <FieldGroup>
      {items.length > 0 && (
        <RecordItems>
          {items.map((item) => {
            const variant = variantById.current.get(item.variant_id)
            return (
              <RecordItem
                key={item.variant_id}
                title={variant?.product_name ?? variant?.sku ?? '—'}
                details={[variant?.options_text, variant?.sku]}
                actions={
                  <div className="flex items-center gap-2">
                    <Input
                      type="number"
                      min={1}
                      aria-label={t('admin.fields.quantity.label')}
                      value={item.quantity}
                      onChange={(event) => setQuantity(item.variant_id, Number(event.target.value))}
                      className="w-20 text-end"
                    />
                    <Button
                      type="button"
                      size="icon-xs"
                      variant="destructive-ghost"
                      onClick={() =>
                        onChange(items.filter((other) => other.variant_id !== item.variant_id))
                      }
                    >
                      <TrashIcon className="size-4" />
                      <span className="sr-only">{t('admin.actions.remove')}</span>
                    </Button>
                  </div>
                }
              />
            )
          })}
        </RecordItems>
      )}
      <Field>
        <FieldLabel>
          {t('admin.components.create_line_items_action_editor.variant_label')}
        </FieldLabel>
        <ResourceCombobox<Variant>
          queryKey="promotion-create-line-items-variant-picker"
          value=""
          onChange={(id) => id && addVariant(id)}
          search={async (query) => {
            const res = await adminClient.variants.list({ search: query, limit: 8 })
            for (const variant of res.data) variantById.current.set(variant.id, variant)
            return res
          }}
          minSearchLength={VARIANT_SEARCH_MIN_LENGTH}
          hydrate={async () => ({ data: [] })}
          getOptionLabel={(variant) => variant.product_name ?? variant.sku ?? variant.id}
          renderOption={(variant) => (
            <div className="flex flex-col">
              <span className="font-medium">
                {variant.product_name ?? variant.sku ?? variant.id}
              </span>
              <span className="text-xs text-muted-foreground">
                {variant.options_text && <span>{variant.options_text} · </span>}
                {t('admin.orders.detail.variant_search.sku_prefix')}: {variant.sku || '—'} ·{' '}
                {formatPrice(variant.price)}
              </span>
            </div>
          )}
          placeholder={t('admin.components.create_line_items_action_editor.search_placeholder')}
        />
        <FieldError errors={[error]} />
      </Field>
    </FieldGroup>
  )
}
