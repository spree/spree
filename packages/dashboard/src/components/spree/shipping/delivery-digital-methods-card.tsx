import type { DeliveryMethod } from '@spree/admin-sdk'
import { Can, Subject } from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardContent,
  Section,
  SectionActions,
  SectionHeader,
  SectionTitle,
} from '@spree/dashboard-ui'
import { PlusIcon, ZapIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import { DeliveryMethodList } from './delivery-method-list'
import { useMethodSheetNavigation } from './use-method-sheet-navigation'

/** Methods delivered without a destination of any kind. */
export function DeliveryDigitalMethodsCard({ methods }: { methods: DeliveryMethod[] }) {
  const { t } = useTranslation()
  const { openNewMethod } = useMethodSheetNavigation()

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="blue">
          <ZapIcon />
          {t('admin.delivery_profiles.detail.digital_title')}
        </SectionTitle>
        {methods.length === 0 && (
          <Can I="create" a={Subject.DeliveryMethod}>
            <SectionActions>
              <Button
                type="button"
                variant="outline"
                size="sm"
                onClick={() => openNewMethod({ provider: 'digital' })}
              >
                <PlusIcon className="size-4" />
                {t('admin.delivery_profiles.detail.add_digital_method')}
              </Button>
            </SectionActions>
          </Can>
        )}
      </SectionHeader>
      <Card>
        {methods.length > 0 ? (
          <DeliveryMethodList methods={methods} />
        ) : (
          <CardContent className="py-4 text-muted-foreground">
            {t('admin.delivery_profiles.detail.digital_empty')}
          </CardContent>
        )}
      </Card>
    </Section>
  )
}
