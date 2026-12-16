import { TagCombobox, useTranslation } from '@spree/dashboard-core'
import { Field, FieldGroup, FieldLabel } from '@spree/dashboard-ui'
import { useMemo, useState } from 'react'
import { EditorShell } from './editor-shell'
import { MatchPolicyPicker } from './match-policy-picker'
import type { PromotionRuleEditorContext } from './types'

const MATCH_POLICIES = ['any', 'all', 'none'] as const
type MatchPolicy = (typeof MATCH_POLICIES)[number]

/**
 * Product tags an order's products must carry. Item-level actions discount
 * only the tagged products, or under `none` everything but them.
 */
export function TagRuleEditor({ draft, onSave, onClose }: PromotionRuleEditorContext) {
  const { t } = useTranslation()
  const matchPolicies = useMemo(
    () =>
      MATCH_POLICIES.map((value) => ({
        value,
        label: t(`admin.promotions.rules.tag.match_policy.${value}.label`),
        description: t(`admin.promotions.rules.tag.match_policy.${value}.description`),
      })),
    [t],
  )

  const initialMatchPolicy = draft.preferences?.match_policy as MatchPolicy | undefined
  const [matchPolicy, setMatchPolicy] = useState<MatchPolicy>(
    initialMatchPolicy && MATCH_POLICIES.includes(initialMatchPolicy) ? initialMatchPolicy : 'any',
  )
  const [tags, setTags] = useState<string[]>(
    Array.isArray(draft.preferences?.tags) ? (draft.preferences.tags as string[]) : [],
  )

  function handleSave() {
    onSave({ ...draft, preferences: { ...draft.preferences, match_policy: matchPolicy, tags } })
    onClose()
  }

  return (
    <EditorShell onSave={handleSave} onCancel={onClose} pending={false}>
      <MatchPolicyPicker policies={matchPolicies} value={matchPolicy} onChange={setMatchPolicy} />

      <FieldGroup>
        <Field>
          <FieldLabel htmlFor="promotion-rule-tags">
            {t('admin.promotions.rules.tag.label')}
          </FieldLabel>
          <TagCombobox
            id="promotion-rule-tags"
            taggableType="product"
            value={tags}
            onChange={setTags}
            placeholder={t('admin.promotions.rules.tag.placeholder')}
          />
        </Field>
      </FieldGroup>
    </EditorShell>
  )
}
