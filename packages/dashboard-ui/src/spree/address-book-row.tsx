import { MapPinIcon } from 'lucide-react'
import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { Badge } from '../ui/badge'
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from '../ui/data-table'
import { Item, ItemActions, ItemContent, ItemMedia, ItemTitle } from '../ui/item'
import { AddressBlock, type AddressBlockValue } from './address-block'
import { RowActions } from './row-actions'

/** What every address book row needs, whoever owns the book. */
export interface AddressBookEntry extends AddressBlockValue {
  id: string
  label?: string | null
  is_default_billing?: boolean | null
  is_default_shipping?: boolean | null
}

/**
 * One row of an address book — the labelled address, which defaults it holds,
 * and the actions on it behind a menu.
 *
 * Shared so a customer's book and a company node's read the same: they are the
 * same thing seen from different owners, and a merchant moving between them
 * should not have to learn two layouts.
 */
export function AddressBookRow({
  address,
  canEdit = true,
  inheritedFrom,
  onEdit,
  onRemove,
  onSetDefaultBilling,
  onSetDefaultShipping,
}: {
  address: AddressBookEntry
  canEdit?: boolean
  /**
   * Names the book this entry is inherited from. An inherited entry is read
   * only here, and its defaults are its owner's, so neither is shown.
   */
  inheritedFrom?: string | null
  onEdit: () => void
  onRemove: () => void
  /** Omit either to hide that action — a book with one address has no choice. */
  onSetDefaultBilling?: () => void
  onSetDefaultShipping?: () => void
}) {
  const { t } = useTranslation()
  const inherited = inheritedFrom != null
  const isDefaultBilling = !inherited && address.is_default_billing
  const isDefaultShipping = !inherited && address.is_default_shipping

  return (
    <Item variant="outline" className="items-start">
      <ItemContent className="min-w-0">
        {(address.label || inherited || isDefaultBilling || isDefaultShipping) && (
          <ItemTitle className="flex-wrap">
            {address.label}
            {inherited && (
              <Badge variant="secondary">
                {t('admin.address_book.inherited_from', { name: inheritedFrom })}
              </Badge>
            )}
            {isDefaultBilling && (
              <Badge variant="outline">{t('admin.address_book.default_billing')}</Badge>
            )}
            {isDefaultShipping && (
              <Badge variant="outline">{t('admin.address_book.default_shipping')}</Badge>
            )}
          </ItemTitle>
        )}
        <AddressBlock address={address} />
      </ItemContent>

      {canEdit && !inherited && (
        <ItemActions>
          <RowActions
            actions={[
              { key: 'edit', onSelect: onEdit },
              {
                key: 'set_default_billing',
                label: t('admin.address_book.set_default_billing'),
                visible: !!onSetDefaultBilling && !address.is_default_billing,
                onSelect: () => onSetDefaultBilling?.(),
              },
              {
                key: 'set_default_shipping',
                label: t('admin.address_book.set_default_shipping'),
                visible: !!onSetDefaultShipping && !address.is_default_shipping,
                onSelect: () => onSetDefaultShipping?.(),
              },
              { key: 'delete', destructive: true, onSelect: onRemove },
            ]}
          />
        </ItemActions>
      )}
    </Item>
  )
}

/**
 * An address book as a table, for a detail page's main column: one row per
 * address, its labels and defaults beside it, the actions at the end. Fill it
 * with `AddressBookTableRow`s; the card around it is the caller's.
 */
export function AddressBookTable({ children }: { children: ReactNode }) {
  const { t } = useTranslation()
  return (
    <Table roundedTop>
      <TableHeader>
        <TableRow>
          <TableHead>{t('admin.address_book.columns.address')}</TableHead>
          <TableHead>{t('admin.address_book.columns.defaults')}</TableHead>
          <TableHead className="w-10" />
        </TableRow>
      </TableHeader>
      <TableBody>{children}</TableBody>
    </Table>
  )
}

/** One address in an `AddressBookTable`; takes the same props as `AddressBookRow`. */
export function AddressBookTableRow({
  address,
  canEdit = true,
  inheritedFrom,
  onEdit,
  onRemove,
  onSetDefaultBilling,
  onSetDefaultShipping,
}: Parameters<typeof AddressBookRow>[0]) {
  const { t } = useTranslation()
  const inherited = inheritedFrom != null
  const isDefaultBilling = !inherited && address.is_default_billing
  const isDefaultShipping = !inherited && address.is_default_shipping

  return (
    <TableRow>
      <TableCell>
        {address.label && <div className="font-medium text-base">{address.label}</div>}
        <AddressBlock address={address} />
      </TableCell>
      <TableCell>
        <span className="flex flex-wrap gap-1.5">
          {inherited && (
            <Badge variant="secondary">
              {t('admin.address_book.inherited_from', { name: inheritedFrom })}
            </Badge>
          )}
          {isDefaultBilling && (
            <Badge variant="outline">{t('admin.address_book.default_billing')}</Badge>
          )}
          {isDefaultShipping && (
            <Badge variant="outline">{t('admin.address_book.default_shipping')}</Badge>
          )}
          {!inherited && !isDefaultBilling && !isDefaultShipping && (
            <span className="text-muted-foreground">—</span>
          )}
        </span>
      </TableCell>
      <TableCell className="w-10 text-right">
        {canEdit && !inherited && (
          <RowActions
            actions={[
              { key: 'edit', onSelect: onEdit },
              {
                key: 'set_default_billing',
                label: t('admin.address_book.set_default_billing'),
                visible: !!onSetDefaultBilling && !address.is_default_billing,
                onSelect: () => onSetDefaultBilling?.(),
              },
              {
                key: 'set_default_shipping',
                label: t('admin.address_book.set_default_shipping'),
                visible: !!onSetDefaultShipping && !address.is_default_shipping,
                onSelect: () => onSetDefaultShipping?.(),
              },
              { key: 'delete', destructive: true, onSelect: onRemove },
            ]}
          />
        )}
      </TableCell>
    </TableRow>
  )
}

/**
 * An address book as a list, each address a row with a pin, its label and
 * defaults over it, and the actions at the end — the look of the store's
 * payment methods. Fill it with `AddressBookListRow`s inside a card.
 */
export function AddressBookList({ children }: { children: ReactNode }) {
  return <ul className="mx-5 divide-y">{children}</ul>
}

/** One address in an `AddressBookList`; takes the same props as `AddressBookRow`. */
export function AddressBookListRow({
  address,
  canEdit = true,
  inheritedFrom,
  onEdit,
  onRemove,
  onSetDefaultBilling,
  onSetDefaultShipping,
}: Parameters<typeof AddressBookRow>[0]) {
  const { t } = useTranslation()
  const inherited = inheritedFrom != null
  const isDefaultBilling = !inherited && address.is_default_billing
  const isDefaultShipping = !inherited && address.is_default_shipping

  return (
    <li data-testid="address-book-row">
      <Item className="flex-nowrap items-start gap-3 rounded-none border-0 px-0 py-4">
        <ItemMedia className="flex size-10 shrink-0 items-center justify-center rounded-xl border border-border-card bg-muted text-muted-foreground [&_svg]:size-4">
          <MapPinIcon />
        </ItemMedia>
        <ItemContent className="min-w-0">
          {(address.label || inherited || isDefaultBilling || isDefaultShipping) && (
            <ItemTitle className="flex-wrap">
              {address.label}
              {inherited && (
                <Badge variant="secondary">
                  {t('admin.address_book.inherited_from', { name: inheritedFrom })}
                </Badge>
              )}
              {isDefaultBilling && (
                <Badge variant="outline">{t('admin.address_book.default_billing')}</Badge>
              )}
              {isDefaultShipping && (
                <Badge variant="outline">{t('admin.address_book.default_shipping')}</Badge>
              )}
            </ItemTitle>
          )}
          <AddressBlock address={address} />
        </ItemContent>
        {canEdit && !inherited && (
          <ItemActions className="shrink-0">
            <RowActions
              actions={[
                { key: 'edit', onSelect: onEdit },
                {
                  key: 'set_default_billing',
                  label: t('admin.address_book.set_default_billing'),
                  visible: !!onSetDefaultBilling && !address.is_default_billing,
                  onSelect: () => onSetDefaultBilling?.(),
                },
                {
                  key: 'set_default_shipping',
                  label: t('admin.address_book.set_default_shipping'),
                  visible: !!onSetDefaultShipping && !address.is_default_shipping,
                  onSelect: () => onSetDefaultShipping?.(),
                },
                { key: 'delete', destructive: true, onSelect: onRemove },
              ]}
            />
          </ItemActions>
        )}
      </Item>
    </li>
  )
}
