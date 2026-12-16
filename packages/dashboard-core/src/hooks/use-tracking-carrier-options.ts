import type { CountryCode } from '@spree/core'
import { useMemo } from 'react'
import { useTranslation } from 'react-i18next'
import { useDisplayName } from './use-display-name'

/** One registered carrier, as the Admin and Seller APIs list them. */
export interface TrackingCarrierEntry {
  id: string
  name: string
  country?: CountryCode | null
}

/**
 * What a carrier picker renders: the carrier ids, and a label for each.
 *
 * A brand that runs a separate tracking site per country is registered once
 * per country under the same name, so those entries get the country appended
 * ("InPost (Poland)", "InPost (United Kingdom)"). A name used once stays as
 * it is, and an id the registry does not know reads as entered.
 */
export function useTrackingCarrierOptions(carriers: TrackingCarrierEntry[] | undefined) {
  const countryName = useDisplayName('region')
  const { i18n } = useTranslation()
  const locale = i18n.language

  return useMemo(() => {
    const collator = new Intl.Collator(locale)
    const entries = carriers ?? []
    const uses = new Map<string, number>()
    for (const { name } of entries) uses.set(name, (uses.get(name) ?? 0) + 1)

    const labels = new Map(
      entries.map(({ id, name, country }) => [
        id,
        country && (uses.get(name) ?? 0) > 1
          ? `${name} (${countryName(country) ?? country})`
          : name,
      ]),
    )

    const carrierLabel = (id: string) => labels.get(id) ?? id

    return {
      // Sorted here rather than by the API: the country is named in the admin
      // language, and an accented name belongs beside its plain-letter neighbours.
      carrierKeys: [...labels.keys()].sort((a, b) =>
        collator.compare(carrierLabel(a), carrierLabel(b)),
      ),
      carrierLabel,
    }
  }, [carriers, countryName, locale])
}
