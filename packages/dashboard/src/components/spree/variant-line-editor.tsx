import type { Variant } from '@spree/admin-sdk'
import type { CurrencyCode } from '@spree/core'
import { adminClient, formatPrice, ResourcePickerSheet } from '@spree/dashboard-core'
import {
  Button,
  CardContent,
  Empty,
  EmptyContent,
  EmptyDescription,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  Input,
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from '@spree/dashboard-ui'
import { PackageIcon, PlusIcon, TrashIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import { VARIANT_SEARCH_MIN_LENGTH } from '../../lib/variant-search'
import { VariantLink } from './variant-link'

/**
 * What a line needs to render: enough of a variant to name and picture it.
 *
 * Structural rather than the SDK's `Variant`, so a line can be seeded from a
 * saved document's items — those carry the same four facts under their own
 * names and are not variants. A search result satisfies it as it stands.
 */
export interface VariantLineVariant {
  id: string
  sku?: string | null
  product_name?: string | null
  thumbnail_url?: string | null
}

/** One SKU the merchant is putting on a transfer or a purchase order. */
export interface VariantLine {
  variant: VariantLineVariant
  quantity: number
  /** Only purchase orders have a cost; transfers move stock already owned. */
  unitCost?: string
}

export interface CostedVariantLine extends VariantLine {
  unitCost: string
}

/**
 * Folds a whole picked batch into the existing lines, in one pass.
 *
 * Adding a batch one variant at a time reads the same `lines` for every call,
 * so only the last pick of a multi-select survives. Taking the batch whole is
 * what makes picking several products at once add several lines.
 */
export function addVariantsToLines(
  lines: VariantLine[],
  variants: VariantLineVariant[],
  withCost: boolean,
): VariantLine[] {
  if (variants.length === 0) return lines
  const next = [...lines]
  // Indexed rather than scanned per variant: "select all matching" pages
  // through the whole catalogue, so a batch can be thousands of variants long
  // and a scan inside the loop would stall the page.
  const indexByVariantId = new Map(next.map((line, index) => [line.variant.id, index]))

  for (const variant of variants) {
    const index = indexByVariantId.get(variant.id)
    if (index === undefined) {
      next.push({ variant, quantity: 1, unitCost: withCost ? '' : undefined })
      indexByVariantId.set(variant.id, next.length - 1)
    } else {
      next[index] = { ...next[index], quantity: next[index].quantity + 1 }
    }
  }
  return next
}

/**
 * Picks SKUs and their quantities for a draft inventory document.
 *
 * Shared by the new-transfer and new-purchase-order screens: both pick a
 * variant, both count units, and only the purchase order asks what they cost.
 */
export function VariantLineEditor({
  lines,
  onChange,
  currency,
  quantityLabel,
  withCost = false,
  stockLocationId,
  requireStockLocation = false,
  pickerOpen,
  onPickerOpenChange,
}: {
  lines: VariantLine[]
  onChange: (lines: VariantLine[]) => void
  /** Currency symbol context for the cost column; purchase orders only. */
  currency?: CurrencyCode
  quantityLabel: string
  withCost?: boolean
  /**
   * Offer only SKUs this warehouse could actually send. Transfers pass their
   * source; a purchase order passes nothing, because buying stock in is how a
   * merchant gets what they do not have.
   */
  stockLocationId?: string | null
  /** Refuse to open the picker until a warehouse is chosen. */
  requireStockLocation?: boolean
  /**
   * The picker's open state, owned by the card so its header can carry the
   * "Add a product" button beside the title — where every other card on these
   * screens puts its actions.
   */
  pickerOpen: boolean
  onPickerOpenChange: (open: boolean) => void
}) {
  const { t } = useTranslation()
  // Nothing sensible to search until the source is known, and offering the
  // whole catalogue invites a line the warehouse cannot send — which is only
  // refused later, per line, when the transfer is marked in transit.
  const locked = !!requireStockLocation && !stockLocationId

  function update(variantId: string, patch: Partial<VariantLine>) {
    onChange(lines.map((line) => (line.variant.id === variantId ? { ...line, ...patch } : line)))
  }

  function remove(variantId: string) {
    onChange(lines.filter((line) => line.variant.id !== variantId))
  }

  // Rendered straight inside the caller's Card: the table runs edge to edge
  // like every other nested list, and only the empty state takes padding.
  return (
    <>
      {/* A sheet rather than a one-at-a-time combobox: a delivery is picked in
          one pass, and the same picker the catalogue screens use already does
          searching, paging and select-all. */}
      <ResourcePickerSheet<Variant>
        open={pickerOpen}
        onOpenChange={onPickerOpenChange}
        // Keyed by warehouse: the same query means different things at two
        // sources, and a cached result would offer the wrong shelf's SKUs.
        queryKey={`inventory-line-variant-picker:${stockLocationId ?? 'any'}`}
        selectedIds={lines.map((line) => line.variant.id)}
        onConfirm={(_ids, variants) => onChange(addVariantsToLines(lines, variants, withCost))}
        search={async (query, page) =>
          adminClient.variants.list({
            ...(query ? { search: query } : {}),
            limit: 25,
            page,
            ...(stockLocationId ? { available_at_stock_location: stockLocationId } : {}),
          })
        }
        minSearchLength={VARIANT_SEARCH_MIN_LENGTH}
        getOptionLabel={(variant) => variant.product_name ?? variant.sku ?? variant.id}
        getOptionImageUrl={(variant) => variant.thumbnail_url}
        getOptionSubtitle={(variant) =>
          `${t('admin.inventory_lines.columns.sku')} ${variant.sku ?? '—'} · ${formatPrice(variant.price)}`
        }
        title={t('admin.inventory_lines.picker_title')}
        searchPlaceholder={t('admin.inventory_lines.search_placeholder')}
      />

      {lines.length === 0 ? (
        <CardContent>
          <Empty className="border-0 p-4">
            <EmptyHeader>
              <EmptyMedia variant="icon">
                <PackageIcon />
              </EmptyMedia>
              <EmptyTitle>{t('admin.inventory_lines.empty_title')}</EmptyTitle>
              <EmptyDescription>
                {locked
                  ? t('admin.inventory_lines.pick_source_first')
                  : t('admin.inventory_lines.empty_description')}
              </EmptyDescription>
            </EmptyHeader>
            <EmptyContent>
              <Button
                type="button"
                variant="outline"
                size="sm"
                disabled={locked}
                onClick={() => onPickerOpenChange(true)}
              >
                <PlusIcon className="size-4" />
                {t('admin.inventory_lines.add_label')}
              </Button>
            </EmptyContent>
          </Empty>
        </CardContent>
      ) : (
        <Table roundedTop scrollX>
          <TableHeader>
            <TableRow>
              <TableHead>{t('admin.inventory_lines.columns.variant')}</TableHead>
              <TableHead className="text-right">{quantityLabel}</TableHead>
              {withCost && (
                <TableHead className="text-right">
                  {t('admin.inventory_lines.columns.unit_cost')}
                </TableHead>
              )}
              <TableHead className="w-10" />
            </TableRow>
          </TableHeader>
          <TableBody>
            {lines.map(({ variant, quantity, unitCost }) => (
              <TableRow key={variant.id}>
                <TableCell>
                  {/* No product link: this form has unsaved work in it, and
                        the row reads the same as the ones on the saved
                        document. */}
                  <VariantLink
                    name={variant.product_name ?? variant.sku ?? variant.id}
                    sku={variant.sku}
                    thumbnailUrl={variant.thumbnail_url}
                  />
                </TableCell>
                <TableCell className="text-right">
                  <Input
                    type="number"
                    min={1}
                    value={quantity}
                    onChange={(event) =>
                      update(variant.id, { quantity: Number(event.target.value) })
                    }
                    className="ml-auto w-20 text-right tabular-nums"
                    aria-label={quantityLabel}
                  />
                </TableCell>
                {withCost && (
                  <TableCell className="text-right">
                    <InputGroup className="ml-auto w-36">
                      <InputGroupAddon>
                        <InputGroupText>{currency ?? ''}</InputGroupText>
                      </InputGroupAddon>
                      {/* Text, not a number input: browsers disagree on what a
                          comma means there, and Safari in English reads
                          "3,80" as 380. The form reads it in the admin's own
                          format instead. */}
                      <InputGroupInput
                        type="text"
                        inputMode="decimal"
                        value={unitCost ?? ''}
                        onChange={(event) => update(variant.id, { unitCost: event.target.value })}
                        className="text-right tabular-nums"
                        aria-label={t('admin.inventory_lines.columns.unit_cost')}
                      />
                    </InputGroup>
                  </TableCell>
                )}
                <TableCell className="text-right">
                  <Button
                    type="button"
                    size="icon-xs"
                    variant="destructive-ghost"
                    onClick={() => remove(variant.id)}
                  >
                    <TrashIcon className="size-4" />
                    <span className="sr-only">{t('admin.actions.remove')}</span>
                  </Button>
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      )}
    </>
  )
}
