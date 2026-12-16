import {
  Combobox,
  ComboboxChip,
  ComboboxChips,
  ComboboxChipsInput,
  ComboboxContent,
  ComboboxEmpty,
  ComboboxItem,
  ComboboxList,
  ComboboxValue,
  useComboboxAnchor,
} from '@spree/dashboard-ui'
import { useQuery } from '@tanstack/react-query'
import { useMemo, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { getApiClient } from '../api-client'
import { useAuth } from '../hooks/use-auth'
import type { TaggableType } from '../lib/table-registry'
import { useTenantId } from '../providers/tenant-provider'

export type { TaggableType }

// The API reuses a tag whatever its letter case, so typed text that matches a
// known tag resolves to it rather than offering to create a near-duplicate.
function resolveTag(typed: string, knownTags: string[]) {
  const lowered = typed.toLowerCase()
  return knownTags.find((tag) => tag.toLowerCase() === lowered) ?? typed
}

export function TagCombobox({
  id,
  taggableType,
  value,
  onChange,
  placeholder,
}: {
  /** The text input's id, so a label's `htmlFor` can point at it. */
  id?: string
  taggableType: TaggableType
  value: string[]
  onChange: (value: string[]) => void
  placeholder?: string
}) {
  const { t } = useTranslation()
  const resolvedPlaceholder = placeholder ?? t('admin.components.tag_combobox.placeholder')
  const anchorRef = useComboboxAnchor()
  const [inputValue, setInputValue] = useState('')
  const { isAuthenticated } = useAuth()
  const tenantId = useTenantId()

  // Through the registered client, so a panel without a tag vocabulary
  // simply has none rather than calling an API it holds no key for.
  const tagsClient = getApiClient().tags

  const { data } = useQuery({
    // Tenant-scoped: tag vocabularies are per-store, so a shared key would
    // serve one store's tags to the next for as long as the result stays fresh.
    queryKey: ['panel-tags', tenantId, taggableType],
    queryFn: () => tagsClient?.list({ taggable_type: taggableType }),
    enabled: isAuthenticated && Boolean(tagsClient),
    staleTime: 60_000,
  })

  const existingTags = data?.data?.map((t) => t.name) ?? []

  // Append the typed value as a "Create" candidate so the user can confirm new tags
  // via the dropdown (in addition to the Enter shortcut).
  const items = useMemo(() => {
    const set = new Set([...existingTags, ...value])
    const trimmed = inputValue.trim()
    if (trimmed) set.add(resolveTag(trimmed, [...value, ...existingTags]))
    return Array.from(set)
  }, [existingTags, value, inputValue])

  const handleKeyDown = (e: React.KeyboardEvent<HTMLInputElement>) => {
    if (e.key === 'Enter' && inputValue.trim()) {
      e.preventDefault()
      const tag = resolveTag(inputValue.trim(), [...value, ...existingTags])
      if (!value.includes(tag)) onChange([...value, tag])
      setInputValue('')
    }
  }

  return (
    <Combobox multiple items={items} value={value} onValueChange={onChange}>
      <ComboboxChips ref={anchorRef}>
        <ComboboxValue>
          {(selectedValues: string[]) =>
            selectedValues.map((tag) => <ComboboxChip key={tag}>{tag}</ComboboxChip>)
          }
        </ComboboxValue>
        <ComboboxChipsInput
          id={id}
          placeholder={resolvedPlaceholder}
          value={inputValue}
          onChange={(e) => setInputValue((e.target as HTMLInputElement).value)}
          onKeyDown={handleKeyDown}
        />
      </ComboboxChips>
      <ComboboxContent anchor={anchorRef}>
        <ComboboxEmpty>{t('admin.components.tag_combobox.empty_hint')}</ComboboxEmpty>
        <ComboboxList>
          {(tag: string) => {
            const isSelected = value.includes(tag)
            const isExisting = existingTags.includes(tag)
            return (
              <ComboboxItem key={tag} value={tag}>
                {isExisting || isSelected
                  ? tag
                  : t('admin.components.tag_combobox.create_option', { tag })}
              </ComboboxItem>
            )
          }}
        </ComboboxList>
      </ComboboxContent>
    </Combobox>
  )
}
