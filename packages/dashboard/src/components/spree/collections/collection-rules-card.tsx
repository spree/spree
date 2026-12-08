import type { CollectionRuleTypeDefinition, CustomFieldDefinition } from '@spree/admin-sdk'
import { COLLECTION_RULE_MATCH_POLICIES, isCurrencyCode, MATCH_POLICIES } from '@spree/core'
import {
  CurrencySelect,
  ResourceCombobox,
  TagCombobox,
  typeLabel,
  useStore,
  useTenantId,
} from '@spree/dashboard-core'
import {
  Alert,
  AlertDescription,
  Button,
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
  Checkbox,
  Field,
  FieldError,
  FieldLabel,
  Input,
  InputGroup,
  InputGroupAddon,
  InputGroupInput,
  InputGroupText,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Switch,
} from '@spree/dashboard-ui'
import { PlusIcon, Trash2Icon } from '@spree/dashboard-ui/icons'
import { useQuery } from '@tanstack/react-query'
import { useState } from 'react'
import { Controller, type UseFormReturn, useFieldArray } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { categoryAutocompleteProps } from '../../../hooks/use-categories'
import { useCollectionRuleTypes } from '../../../hooks/use-collections'
import { customFieldDefinitionAutocompleteProps } from '../../../hooks/use-custom-field-definitions'
import { productTypeAutocompleteProps } from '../../../hooks/use-product-types'
import { sellerAutocompleteProps } from '../../../hooks/use-sellers'
import {
  blankCollectionRule,
  type CollectionFormValues,
  type CollectionRuleFormValues,
} from '../../../schemas/collection'

type MatchPolicy = CollectionRuleFormValues['match_policy']

/** The conditions a custom field rule accepts per field type, as `CollectionRules::CustomField` validates them. */
const CUSTOM_FIELD_POLICIES: Record<string, readonly string[]> = {
  number: ['is_equal_to', 'is_not_equal_to', 'greater_than', 'less_than'],
  boolean: ['is_equal_to', 'is_not_equal_to'],
  text: [
    'is_equal_to',
    'is_not_equal_to',
    'contains',
    'does_not_contain',
    'starts_with',
    'ends_with',
  ],
}

function customFieldPolicies(fieldType: string | undefined): readonly string[] | undefined {
  if (!fieldType) return undefined
  return CUSTOM_FIELD_POLICIES[fieldType] ?? CUSTOM_FIELD_POLICIES.text
}

/** The definition a custom field rule names, loaded through the picker's query. */
function useRuleCustomFieldDefinition(
  form: UseFormReturn<CollectionFormValues>,
  index: number,
  picked: CustomFieldDefinition | null = null,
) {
  const preferences = form.watch(`rules.${index}.preferences`)
  const definitionId = (preferences?.custom_field_definition_id as string | undefined) ?? null
  const picker = customFieldDefinitionPicker(`collection-rule-custom-field-${index}`)
  const tenantId = useTenantId()
  const { data: hydrated } = useQuery({
    queryKey: [picker.queryKey, tenantId, 'hydrate', definitionId],
    queryFn: () => picker.hydrate([definitionId as string]),
    enabled: !!definitionId && picked?.id !== definitionId,
    staleTime: 60_000,
  })
  return picked?.id === definitionId ? picked : hydrated?.data[0]
}

/** Rule types whose value names a record, and the picker that finds it. */
const RECORD_PICKERS = {
  category: categoryAutocompleteProps,
  product_type: productTypeAutocompleteProps,
  seller: sellerAutocompleteProps,
} as const

/** Where a new rule of these kinds starts: "Recently published" counts days back. */
const RULE_SEED_VALUES: Record<string, string> = { available_on: '30' }

/** Kinds whose control replaces the condition: a switch, or a number of days only "is equal to" reads. */
const NO_CONDITION_TYPES = new Set(['sale', 'available_on'])

/** Product custom fields marked for collection rules; the value input follows the field's type. */
const customFieldDefinitionPicker = customFieldDefinitionAutocompleteProps('product', {
  collection_condition_eq: true,
})

/**
 * Membership card: the rules that pick products automatically. Membership
 * mixes rule-matched products with ones picked by hand in the products card,
 * so a collection with no rules is simply curated by hand.
 *
 * The rules array is a sync setter server-side — what's rendered here is the
 * complete desired state, so removing a row deletes that rule on save.
 */
export function CollectionRulesCard({
  form,
  inert = false,
}: {
  form: UseFormReturn<CollectionFormValues>
  /** The saved rules are not applied: left on a collection that was manual before 6.1. */
  inert?: boolean
}) {
  const { t } = useTranslation()
  const { errors } = form.formState

  const rules = useFieldArray({ control: form.control, name: 'rules', keyName: '_key' })

  // Rule kinds come from the server registry, so a plugin-registered rule shows
  // up here without a dashboard change. Labels are localized server-side.
  const { data: ruleTypesResponse } = useCollectionRuleTypes()
  const ruleTypes = ruleTypesResponse?.data ?? []
  const typeOptions = ruleTypes.map((ruleType) => ({
    value: ruleType.type,
    label: typeLabel('collection_rule', ruleType.type, ruleType.label),
  }))

  // A new row starts on the type's first relation, so the Select always shows
  // a real option.
  const ruleFor = (type: string): CollectionRuleFormValues => {
    const policies = policiesFor(ruleTypes, type)
    return {
      ...blankCollectionRule(),
      type,
      match_policy: policies[0] ?? 'is_equal_to',
      value: RULE_SEED_VALUES[type] ?? '',
    }
  }
  const rulesMatchPolicyOptions = MATCH_POLICIES.map((value) => ({
    value,
    label: t(`admin.collections.rules_match_policies.${value}`),
  }))

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.collections.rules.title')}</CardTitle>
        <CardDescription>{t('admin.collections.rules.description')}</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-6">
        {inert && (
          <Alert variant="warning">
            <AlertDescription>{t('admin.collections.rules.inert_notice')}</AlertDescription>
          </Alert>
        )}
        {rules.fields.length > 1 && (
          <Field>
            <Controller
              control={form.control}
              name="rules_match_policy"
              render={({ field }) => (
                <Select
                  items={rulesMatchPolicyOptions}
                  value={field.value}
                  onValueChange={field.onChange}
                >
                  <SelectTrigger
                    id="collection-rules-match-policy"
                    data-size="sm"
                    className="w-auto self-start"
                    aria-label={t('admin.collections.fields.rules_match_policy.label')}
                  >
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    {rulesMatchPolicyOptions.map((option) => (
                      <SelectItem key={option.value} value={option.value}>
                        {option.label}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              )}
            />
            <FieldError errors={[errors.rules_match_policy]} />
          </Field>
        )}

        {rules.fields.length > 0 && (
          // Plain rows with a rule between them: the card already frames
          // the rules, so each needs no box of its own.
          <div className="flex flex-col divide-y divide-border">
            {rules.fields.map((ruleField, index) => (
              <RuleRow
                key={ruleField._key}
                form={form}
                index={index}
                ruleTypes={ruleTypes}
                typeOptions={typeOptions}
                onTypeChange={(type) =>
                  rules.update(index, { ...ruleFor(type), id: form.getValues(`rules.${index}.id`) })
                }
                onRemove={() => rules.remove(index)}
              />
            ))}
          </div>
        )}

        <Button
          type="button"
          variant="outline"
          size="sm"
          className="self-start"
          onClick={() => rules.append(ruleFor(typeOptions[0]?.value ?? 'tag'))}
        >
          <PlusIcon className="size-4" />
          {t('admin.collections.rules.add')}
        </Button>
      </CardContent>
    </Card>
  )
}

function policiesFor(ruleTypes: CollectionRuleTypeDefinition[], type: string): MatchPolicy[] {
  const known: readonly string[] = COLLECTION_RULE_MATCH_POLICIES
  const listed = ruleTypes.find((ruleType) => ruleType.type === type)?.match_policies
  return (listed ?? COLLECTION_RULE_MATCH_POLICIES).filter((policy): policy is MatchPolicy =>
    known.includes(policy),
  )
}

function RuleRow({
  form,
  index,
  ruleTypes,
  typeOptions,
  onTypeChange,
  onRemove,
}: {
  form: UseFormReturn<CollectionFormValues>
  index: number
  ruleTypes: CollectionRuleTypeDefinition[]
  typeOptions: { value: string; label: string }[]
  onTypeChange: (type: string) => void
  onRemove: () => void
}) {
  const { t } = useTranslation()
  const type = form.watch(`rules.${index}.type`)
  const ruleType = ruleTypes.find((entry) => entry.type === type)
  const customFieldType = useRuleCustomFieldDefinition(form, index)?.field_type
  const fieldPolicies = type === 'custom_field' ? customFieldPolicies(customFieldType) : undefined
  const matchPolicyOptions = policiesFor(ruleTypes, type)
    .filter((value) => !fieldPolicies || fieldPolicies.includes(value))
    .map((value) => ({
      value,
      label: t(`admin.collections.rule_match_policies.${value}`),
    }))

  return (
    <div className="flex flex-col gap-3 py-3 first:pt-0 last:pb-0">
      <div className="flex flex-col gap-3 sm:flex-row sm:items-start">
        <Field className="flex-1">
          <FieldLabel className="sr-only">
            {t('admin.collections.fields.rule_type.label')}
          </FieldLabel>
          <Controller
            control={form.control}
            name={`rules.${index}.type`}
            render={({ field }) => (
              <Select
                items={typeOptions}
                value={field.value}
                onValueChange={(next) => {
                  if (next && next !== field.value) onTypeChange(next)
                }}
              >
                <SelectTrigger aria-label={t('admin.collections.fields.rule_type.label')}>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {typeOptions.map((option) => (
                    <SelectItem key={option.value} value={option.value}>
                      {option.label}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            )}
          />
        </Field>

        {type === 'sale' && <OnSaleField form={form} index={index} />}

        {!NO_CONDITION_TYPES.has(type) && (
          <Field className="flex-1">
            <FieldLabel className="sr-only">
              {t('admin.collections.fields.rule_match_policy.label')}
            </FieldLabel>
            <Controller
              control={form.control}
              name={`rules.${index}.match_policy`}
              render={({ field }) => (
                <Select
                  items={matchPolicyOptions}
                  value={field.value}
                  onValueChange={field.onChange}
                >
                  <SelectTrigger aria-label={t('admin.collections.fields.rule_match_policy.label')}>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    {matchPolicyOptions.map((option) => (
                      <SelectItem key={option.value} value={option.value}>
                        {option.label}
                      </SelectItem>
                    ))}
                  </SelectContent>
                </Select>
              )}
            />
          </Field>
        )}

        {ruleType?.value_required !== false && (
          <div className="flex-1">
            <RuleValueField form={form} index={index} type={type} />
          </div>
        )}

        <Button
          type="button"
          variant="destructive-ghost"
          size="icon"
          // Field height (34px), so the button lines up with the row's controls.
          className="size-8.5"
          aria-label={t('admin.collections.rules.remove')}
          onClick={onRemove}
        >
          <Trash2Icon className="size-4" />
        </Button>
      </div>

      <RuleSettings
        form={form}
        index={index}
        type={type}
        usesCurrency={!!ruleType?.schema?.properties?.currency}
      />
    </div>
  )
}

/** On sale or not, as the rule's condition. */
function OnSaleField({
  form,
  index,
}: {
  form: UseFormReturn<CollectionFormValues>
  index: number
}) {
  const { t } = useTranslation()
  const switchId = `collection-rule-on-sale-${index}`

  return (
    <Field orientation="horizontal" className="flex-[2] sm:min-h-9 sm:items-center">
      <Controller
        control={form.control}
        name={`rules.${index}.match_policy`}
        render={({ field }) => (
          <Switch
            id={switchId}
            checked={field.value !== 'is_not_equal_to'}
            onCheckedChange={(checked) =>
              field.onChange(checked ? 'is_equal_to' : 'is_not_equal_to')
            }
          />
        )}
      />
      <FieldLabel htmlFor={switchId}>{t('admin.collections.rules.on_sale')}</FieldLabel>
    </Field>
  )
}

/** Splits a tag rule's value — tags joined by commas — into the tag list. */
function splitTags(value: string | undefined): string[] {
  return (value ?? '')
    .split(',')
    .map((tag) => tag.trim())
    .filter(Boolean)
}

/** The value input, shaped by the rule type. */
function RuleValueField({
  form,
  index,
  type,
}: {
  form: UseFormReturn<CollectionFormValues>
  index: number
  type: string
}) {
  const { t } = useTranslation()
  const { defaultCurrency } = useStore()
  const error = form.formState.errors.rules?.[index]?.value
  const inputId = `collection-rule-value-${index}`
  const label = (
    <FieldLabel className="sr-only" htmlFor={inputId}>
      {t('admin.collections.fields.rule_value.label')}
    </FieldLabel>
  )

  if (type in RECORD_PICKERS) {
    const picker = RECORD_PICKERS[type as keyof typeof RECORD_PICKERS](
      `collection-rule-${type}-${index}`,
    )
    return (
      <Field>
        {label}
        <Controller
          control={form.control}
          name={`rules.${index}.value`}
          render={({ field }) => (
            // The pickers differ only in their record type, which the value
            // (a prefixed id) never exposes.
            <ResourceCombobox
              {...(picker as unknown as Parameters<typeof ResourceCombobox>[0])}
              id={inputId}
              value={field.value || null}
              onChange={(next) => field.onChange(next ?? '')}
            />
          )}
        />
        <FieldError errors={[error]} />
      </Field>
    )
  }

  if (type === 'price') {
    const currency =
      (form.watch(`rules.${index}.preferences`)?.currency as string | null | undefined) ||
      defaultCurrency
    return (
      <Field>
        {label}
        <InputGroup>
          <InputGroupInput
            id={inputId}
            type="text"
            inputMode="decimal"
            placeholder="50.00"
            aria-invalid={!!error || undefined}
            {...form.register(`rules.${index}.value`)}
          />
          <InputGroupAddon align="inline-end">
            <InputGroupText>{currency}</InputGroupText>
          </InputGroupAddon>
        </InputGroup>
        <FieldError errors={[error]} />
      </Field>
    )
  }

  if (type === 'available_on') {
    return (
      <Field>
        <InputGroup>
          <InputGroupInput
            id={inputId}
            type="number"
            min={1}
            step={1}
            aria-label={t('admin.collections.rules.days_label')}
            aria-invalid={!!error || undefined}
            {...form.register(`rules.${index}.value`)}
          />
          <InputGroupAddon align="inline-end">
            <InputGroupText>{t('admin.collections.rules.days')}</InputGroupText>
          </InputGroupAddon>
        </InputGroup>
        <FieldError errors={[error]} />
      </Field>
    )
  }

  if (type === 'tag') {
    return (
      <Field>
        {label}
        <Controller
          control={form.control}
          name={`rules.${index}.value`}
          render={({ field }) => (
            <TagCombobox
              taggableType="product"
              value={splitTags(field.value)}
              onChange={(tags) => field.onChange(tags.join(', '))}
              placeholder={t('admin.collections.rules.tags_placeholder')}
            />
          )}
        />
        <FieldError errors={[error]} />
      </Field>
    )
  }

  if (type === 'custom_field') return <CustomFieldValueField form={form} index={index} />

  return (
    <Field>
      {label}
      <Input
        id={inputId}
        placeholder={t('admin.collections.fields.rule_value.placeholder')}
        aria-invalid={!!error || undefined}
        {...form.register(`rules.${index}.value`)}
      />
      <FieldError errors={[error]} />
    </Field>
  )
}

/** The custom field to compare and the value, typed by the field. */
function CustomFieldValueField({
  form,
  index,
}: {
  form: UseFormReturn<CollectionFormValues>
  index: number
}) {
  const { t } = useTranslation()
  const error = form.formState.errors.rules?.[index]?.value
  const preferences = form.watch(`rules.${index}.preferences`)
  const definitionId = (preferences?.custom_field_definition_id as string | undefined) ?? null
  const picker = customFieldDefinitionPicker(`collection-rule-custom-field-${index}`)
  // The picked record carries the field type. On load the same query the
  // picker hydrates its label from answers it, so this is no extra request.
  const [picked, setPicked] = useState<CustomFieldDefinition | null>(null)
  const fieldType = useRuleCustomFieldDefinition(form, index, picked)?.field_type
  const booleanOptions = ['true', 'false'].map((value) => ({
    value,
    label: t(`admin.collections.rules.boolean_${value}`),
  }))

  return (
    <div className="flex flex-col gap-2">
      <Field>
        <FieldLabel className="sr-only">
          {t('admin.collections.rules.custom_field_label')}
        </FieldLabel>
        <ResourceCombobox<CustomFieldDefinition>
          {...picker}
          placeholder={t('admin.collections.rules.custom_field_placeholder')}
          emptyText={t('admin.collections.rules.custom_field_empty')}
          value={definitionId}
          onChange={(next, record) => {
            setPicked(record)
            form.setValue(
              `rules.${index}.preferences`,
              { ...preferences, custom_field_definition_id: next ?? undefined },
              { shouldDirty: true },
            )
            // A value typed for the previous field means nothing for this one.
            if (next !== definitionId)
              form.setValue(`rules.${index}.value`, '', { shouldDirty: true })
            // Keep the condition only when the new field's type accepts it.
            const allowed = customFieldPolicies(record?.field_type)
            if (allowed && !allowed.includes(form.getValues(`rules.${index}.match_policy`)))
              form.setValue(`rules.${index}.match_policy`, 'is_equal_to', { shouldDirty: true })
          }}
        />
      </Field>
      <Field>
        <FieldLabel className="sr-only" htmlFor={`collection-rule-value-${index}`}>
          {t('admin.collections.fields.rule_value.label')}
        </FieldLabel>
        {fieldType === 'boolean' ? (
          <Controller
            control={form.control}
            name={`rules.${index}.value`}
            render={({ field }) => (
              <Select items={booleanOptions} value={field.value} onValueChange={field.onChange}>
                <SelectTrigger id={`collection-rule-value-${index}`}>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {booleanOptions.map((option) => (
                    <SelectItem key={option.value} value={option.value}>
                      {option.label}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            )}
          />
        ) : (
          <Input
            id={`collection-rule-value-${index}`}
            type={fieldType === 'number' ? 'number' : 'text'}
            step={fieldType === 'number' ? 'any' : undefined}
            placeholder={t('admin.collections.fields.rule_value.placeholder')}
            aria-invalid={!!error || undefined}
            {...form.register(`rules.${index}.value`)}
          />
        )}
        <FieldError errors={[error]} />
      </Field>
    </div>
  )
}

/** Per-type settings under the row: subcategories, currency. */
function RuleSettings({
  form,
  index,
  type,
  usesCurrency,
}: {
  form: UseFormReturn<CollectionFormValues>
  index: number
  type: string
  usesCurrency: boolean
}) {
  const { t } = useTranslation()
  const { defaultCurrency } = useStore()

  if (type === 'category') {
    const preferences = form.watch(`rules.${index}.preferences`)
    const checkboxId = `collection-rule-descendants-${index}`
    return (
      <Field orientation="horizontal">
        <Checkbox
          id={checkboxId}
          checked={Boolean(preferences?.include_descendants)}
          onCheckedChange={(checked) =>
            form.setValue(
              `rules.${index}.preferences`,
              { ...preferences, include_descendants: checked === true },
              { shouldDirty: true },
            )
          }
        />
        <FieldLabel htmlFor={checkboxId} className="font-normal">
          {t('admin.collections.rules.include_descendants')}
        </FieldLabel>
      </Field>
    )
  }

  if (usesCurrency) {
    const preferences = form.watch(`rules.${index}.preferences`)
    const currencyId = `collection-rule-currency-${index}`
    return (
      <Field orientation="horizontal" className="items-center">
        <FieldLabel htmlFor={currencyId} className="font-normal">
          {t('admin.collections.rules.currency_label')}
        </FieldLabel>
        <CurrencySelect
          id={currencyId}
          triggerSize="sm"
          value={isCurrencyCode(preferences?.currency) ? preferences.currency : ''}
          // The store's default is sent as null, so the rule follows the
          // store if its default currency changes.
          onChange={(currency) =>
            form.setValue(
              `rules.${index}.preferences`,
              { ...preferences, currency: currency === defaultCurrency ? null : currency },
              { shouldDirty: true },
            )
          }
        />
      </Field>
    )
  }

  return null
}
