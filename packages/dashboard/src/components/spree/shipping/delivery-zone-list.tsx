import type { DeliveryMethod, DeliveryZone } from '@spree/admin-sdk'
import { Card, CardContent } from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'
import { DeliveryZoneCard, UnrestrictedMethodsCard } from './delivery-zone-card'

/** Every zone with its methods, then the methods that need no zone. */
export function DeliveryZoneList({
  zones,
  methods,
  onEditZone,
  originGroupId,
}: {
  zones: DeliveryZone[]
  methods: DeliveryMethod[]
  onEditZone: (zoneId: string) => void
  /** Set only on a split profile, so a new method lands in the right group. */
  originGroupId?: string
}) {
  const { t } = useTranslation()

  return (
    <>
      {zones.length === 0 && (
        <Card>
          <CardContent className="py-4 text-muted-foreground">
            {t('admin.delivery_profiles.detail.no_zones')}
          </CardContent>
        </Card>
      )}
      {zones.map((zone) => (
        <DeliveryZoneCard
          key={zone.id}
          zone={zone}
          methods={methods.filter((method) => method.delivery_zone_id === zone.id)}
          onEdit={() => onEditZone(zone.id)}
          originGroupId={originGroupId}
        />
      ))}
      <UnrestrictedMethodsCard
        methods={methods.filter((method) => !method.delivery_zone_id)}
        originGroupId={originGroupId}
      />
    </>
  )
}
