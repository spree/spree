import { type CountryCode, intlDisplayName } from '@spree/core'
import { useTranslation } from 'react-i18next'

/**
 * Structural shape of the fields `<AddressBlock>` renders. Lets the design
 * system stay decoupled from `@spree/admin-sdk`'s `Address` type — any
 * object carrying these fields renders fine.
 */
export interface AddressBlockValue {
  full_name?: string | null
  company?: string | null
  address1?: string | null
  address2?: string | null
  city?: string | null
  state_text?: string | null
  postal_code?: string | null
  country_code?: CountryCode | null
  country_name?: string | null
  phone?: string | null
}

/**
 * Resolves a country name localized to the admin UI language via
 * `Intl.DisplayNames`, falling back to the API-provided name (then the ISO
 * code) when the ISO is missing or the runtime lacks coverage.
 */
function localizedCountryName(
  locale: string,
  iso?: CountryCode | null,
  name?: string | null,
): string | null {
  const localized = iso ? intlDisplayName('region', locale, iso) : undefined
  return localized || (name ?? iso ?? null)
}

export function AddressBlock({
  title,
  address,
  emptyText,
}: {
  /** Omitted where the surrounding card already names the address. */
  title?: string
  address: AddressBlockValue | null | undefined
  /** Shown in place of the address when there is none. Defaults to "Not provided". */
  emptyText?: string
}) {
  const { t, i18n } = useTranslation()
  return (
    <div>
      {title && <h6 className="font-semibold text-base mb-1.5">{title}</h6>}
      {address ? (
        <div className="text-base text-muted-foreground flex flex-col gap-0.5">
          <div>{address.full_name}</div>
          {address.company && <div>{address.company}</div>}
          <div>{address.address1}</div>
          {address.address2 && <div>{address.address2}</div>}
          <div>
            {[address.city, address.state_text, address.postal_code].filter(Boolean).join(', ')}
          </div>
          <div>
            {localizedCountryName(i18n.language, address.country_code, address.country_name)}
          </div>
          {address.phone && <div>{address.phone}</div>}
        </div>
      ) : (
        <span className="text-base text-muted-foreground">
          {emptyText ?? t('admin.components.address_block.not_provided')}
        </span>
      )}
    </div>
  )
}
