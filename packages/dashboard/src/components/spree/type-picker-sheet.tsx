import type { ResourceTypeDefinition } from '@spree/admin-sdk'
import { type TypeFamily, typeDescription, typeLabel } from '@spree/dashboard-core'
import {
  Button,
  Item,
  ItemContent,
  ItemDescription,
  ItemTitle,
  Sheet,
  SheetContent,
  SheetDescription,
  SheetFooter,
  SheetHeader,
  SheetTitle,
} from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'

/** A sheet listing a type catalog's entries; picking one hands it back to the caller. */
export function TypePickerSheet({
  family,
  types,
  title,
  description,
  emptyMessage,
  groups,
  otherLabel,
  open,
  onOpenChange,
  onPicked,
}: {
  family: TypeFamily
  types: ResourceTypeDefinition[]
  title: string
  description: string
  emptyMessage?: string
  /** Headings to list the types under, in order. Without them the list is flat. */
  groups?: readonly { label: string; types: readonly string[] }[]
  /** Heading for the types no group names, such as an extension's. */
  otherLabel?: string
  open: boolean
  onOpenChange: (open: boolean) => void
  onPicked: (type: ResourceTypeDefinition) => void
}) {
  const { t } = useTranslation()
  const sections = (groups ?? [])
    .map((group) => ({
      label: group.label,
      types: group.types.flatMap((code) => types.find((type) => type.type === code) ?? []),
    }))
    .concat({
      label: groups ? (otherLabel ?? '') : '',
      types: types.filter((type) => !groups?.some((group) => group.types.includes(type.type))),
    })
    .filter((section) => section.types.length > 0)

  return (
    <Sheet open={open} onOpenChange={onOpenChange}>
      <SheetContent>
        <SheetHeader>
          <SheetTitle>{title}</SheetTitle>
          <SheetDescription>{description}</SheetDescription>
        </SheetHeader>
        <div className="flex min-h-0 flex-1 flex-col overflow-y-auto p-4">
          {types.length === 0 ? (
            <p className="text-base text-muted-foreground">{emptyMessage}</p>
          ) : (
            <div className="flex flex-col gap-6">
              {sections.map((section) => (
                <section key={section.label} className="flex flex-col gap-2">
                  {section.label && <h3 className="text-base font-medium">{section.label}</h3>}
                  {section.types.map((type) => {
                    const typeHelp = typeDescription(family, type.type, type.description)
                    return (
                      <Item
                        key={type.type}
                        variant="outline"
                        render={<button type="button" />}
                        onClick={() => onPicked(type)}
                        className="cursor-pointer text-left hover:bg-accent/50"
                      >
                        <ItemContent>
                          <ItemTitle>{typeLabel(family, type.type, type.label)}</ItemTitle>
                          {typeHelp && (
                            <ItemDescription className="text-xs">{typeHelp}</ItemDescription>
                          )}
                        </ItemContent>
                      </Item>
                    )
                  })}
                </section>
              ))}
            </div>
          )}
        </div>
        <SheetFooter>
          <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>
            {t('admin.actions.cancel')}
          </Button>
        </SheetFooter>
      </SheetContent>
    </Sheet>
  )
}
