import { fieldTypeBoundKind, StoreDatePicker } from '@spree/dashboard-core'
import {
  Button,
  Collapsible,
  CollapsibleContent,
  CollapsibleTrigger,
  cn,
  Field,
  FieldDescription,
  FieldError,
  FieldLabel,
  Input,
  Select,
  SelectContent,
  SelectGroup,
  SelectItem,
  SelectLabel,
  SelectSeparator,
  SelectTrigger,
  SelectValue,
  Switch,
} from '@spree/dashboard-ui'
import { ChevronRightIcon, PlusIcon, Trash2Icon } from '@spree/dashboard-ui/icons'
import { useEffect, useState } from 'react'
import {
  Controller,
  type FieldError as FieldErrorType,
  type UseFormReturn,
  useFieldArray,
} from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { useCustomFieldResourceTypes } from '../../../hooks/use-custom-field-resource-types'
import { slugify } from '../../../lib/slugify'
import {
  type CustomFieldDefinitionFormValues,
  DEFAULT_RESOURCE_TYPES,
  FIELD_TYPES,
  fieldTypeLabel,
  fieldTypeSupportsSearchable,
  fieldTypeSupportsSortable,
  fieldTypeSupportsStorefrontWritable,
  resourceTypeLabel,
  supportsCollectionCondition,
} from '../../../schemas/custom-field-definition'

/** The help under the shopper-writable switch, per kind of record a field is on. */
const WRITABLE_HELP_KEYS: Record<string, string> = {
  order: 'help_order',
  line_item: 'help_line_item',
  company: 'help_company',
}

interface DefinitionFormFieldsProps {
  form: UseFormReturn<CustomFieldDefinitionFormValues>
  /**
   * When true, the `resource_type` picker is rendered. Off by default — the
   * inline create sheet (`CreateDefinitionSheet`) creates definitions for a
   * known owner and pre-fills/hides the resource, but the settings page (where
   * the user picks from a list) opts in.
   */
  showResourceType?: boolean
  /**
   * Disable the `resource_type` picker. Used in edit mode where changing the
   * owner would orphan stored values.
   */
  resourceTypeReadOnly?: boolean
  /**
   * Disable the `field_type` picker. Used in edit mode — flipping the type
   * after values have been stored would leave them misinterpreted by the UI.
   */
  fieldTypeReadOnly?: boolean
}

/**
 * Pure form fields for a custom field definition. The caller supplies the
 * `<form>` element and submit handler — this just renders the controls.
 *
 * Used by:
 *   - `CreateDefinitionSheet` in custom-fields-inline.tsx (the inline card's
 *     empty-state create flow; resource type pre-set and hidden).
 *   - The Settings → Custom field definitions page (create + edit sheets).
 */
export function DefinitionFormFields({
  form,
  showResourceType = false,
  resourceTypeReadOnly = false,
  fieldTypeReadOnly = false,
}: DefinitionFormFieldsProps) {
  const { t } = useTranslation()
  const { errors, dirtyFields } = form.formState
  const fieldType = form.watch('field_type')
  const resourceType = form.watch('resource_type')
  const storefrontVisible = form.watch('storefront_visible')
  const multipleChoices = fieldType === 'choice' && form.watch('validations.multiple')
  const searchableSupported = fieldTypeSupportsSearchable(fieldType)
  // Several stored values have no single sort position.
  const sortableSupported = fieldTypeSupportsSortable(fieldType) && !multipleChoices
  const collectionConditionSupported = supportsCollectionCondition(
    form.watch('resource_type'),
    fieldType,
  )

  const fieldTypeItems = FIELD_TYPES.map((value) => ({
    value,
    label: fieldTypeLabel(value),
  }))

  // From the server's registry. `DEFAULT_RESOURCE_TYPES` covers the first
  // render while that request is in flight, so the select is never empty.
  const { data: resourceTypesResponse } = useCustomFieldResourceTypes()
  const resourceTypeItems = (
    resourceTypesResponse?.data ??
    DEFAULT_RESOURCE_TYPES.map((value) => ({ resource_type: value, name: undefined }))
  ).map(({ resource_type, name }) => ({
    value: resource_type,
    label: resourceTypeLabel(resource_type, name),
  }))
  // A definition made before its type stopped being offered still names it.
  if (resourceType && !resourceTypeItems.some((item) => item.value === resourceType)) {
    resourceTypeItems.push({ value: resourceType, label: resourceTypeLabel(resourceType) })
  }
  // Where shoppers may fill fields in, as the server decides.
  const writableResourceTypes = new Set(
    (resourceTypesResponse?.data ?? [])
      .filter((entry) => entry.storefront_writable)
      .map((entry) => entry.resource_type),
  )
  // Types the dashboard edits come first; the rest are still definable for
  // integrations, but say so, since no screen here fills them in.
  const editableTypes = new Set<string>(DEFAULT_RESOURCE_TYPES)
  const byLabel = (a: { label: string }, b: { label: string }) => a.label.localeCompare(b.label)
  const editableTypeItems = resourceTypeItems
    .filter((item) => editableTypes.has(item.value))
    .sort(byLabel)
  const apiOnlyTypeItems = resourceTypeItems
    .filter((item) => !editableTypes.has(item.value))
    .sort(byLabel)

  return (
    <div className="flex flex-col gap-4">
      {errors.root?.message && (
        <p className="text-base text-destructive" role="alert">
          {errors.root.message}
        </p>
      )}

      <Field>
        <FieldLabel htmlFor="cfd-label">
          {t('admin.fields.custom_field_definition.label.label')}
        </FieldLabel>
        <Input
          id="cfd-label"
          autoFocus
          placeholder={t('admin.fields.custom_field_definition.label.placeholder')}
          aria-invalid={!!errors.label || undefined}
          {...form.register('label', {
            onChange: (event) => {
              // The key follows the label until someone writes their own. An
              // existing field keeps its key: integrations already use it.
              if (fieldTypeReadOnly || dirtyFields.key) return
              form.setValue('key', slugify(event.target.value).replace(/-/g, '_'), {
                shouldValidate: form.formState.isSubmitted,
              })
            },
          })}
        />
        <FieldError errors={[errors.label]} />
      </Field>

      {showResourceType && (
        <Field>
          <FieldLabel htmlFor="cfd-resource-type">
            {t('admin.fields.custom_field_definition.resource_type.label')}
          </FieldLabel>
          <Controller
            name="resource_type"
            control={form.control}
            render={({ field }) => (
              <Select
                items={resourceTypeItems}
                value={field.value}
                onValueChange={(value) => {
                  field.onChange(value)
                  if (!writableResourceTypes.has(String(value))) {
                    form.setValue('storefront_writable', false)
                  }
                  if (!supportsCollectionCondition(String(value), form.getValues('field_type'))) {
                    form.setValue('collection_condition', false)
                  }
                }}
                disabled={resourceTypeReadOnly}
              >
                <SelectTrigger
                  id="cfd-resource-type"
                  aria-invalid={!!errors.resource_type || undefined}
                >
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectGroup>
                    {editableTypeItems.map((o) => (
                      <SelectItem key={o.value} value={o.value}>
                        {o.label}
                      </SelectItem>
                    ))}
                  </SelectGroup>
                  {apiOnlyTypeItems.length > 0 && (
                    <>
                      <SelectSeparator />
                      <SelectGroup>
                        <SelectLabel>
                          {t('admin.fields.custom_field_definition.resource_type.api_only_group')}
                        </SelectLabel>
                        {apiOnlyTypeItems.map((o) => (
                          <SelectItem key={o.value} value={o.value}>
                            {o.label}
                          </SelectItem>
                        ))}
                      </SelectGroup>
                    </>
                  )}
                </SelectContent>
              </Select>
            )}
          />
          {resourceTypeReadOnly && (
            <span className="text-xs text-muted-foreground">
              {t('admin.fields.custom_field_definition.resource_type.read_only_help')}
            </span>
          )}
          <FieldError errors={[errors.resource_type]} />
        </Field>
      )}

      <Field>
        <FieldLabel htmlFor="cfd-field-type">
          {t('admin.fields.custom_field_definition.field_type.label')}
        </FieldLabel>
        <Controller
          name="field_type"
          control={form.control}
          render={({ field }) => (
            <Select
              items={fieldTypeItems}
              value={field.value}
              onValueChange={(value) => {
                field.onChange(value)
                const next = String(value)
                if (!fieldTypeSupportsSearchable(next)) {
                  form.setValue('searchable', false)
                }
                if (!fieldTypeSupportsSortable(next)) {
                  form.setValue('sortable', false)
                }
                if (next !== 'choice') {
                  form.setValue('validations.multiple', false)
                }
                if (!fieldTypeSupportsStorefrontWritable(next)) {
                  form.setValue('storefront_writable', false)
                }
                // A bound means something different for each type.
                form.setValue('validations.min', '')
                form.setValue('validations.max', '')
                if (fieldTypeBoundKind(next) !== 'length') {
                  form.setValue('validations.regex', '')
                }
                if (!supportsCollectionCondition(form.getValues('resource_type'), next)) {
                  form.setValue('collection_condition', false)
                }
                form.clearErrors(['searchable', 'sortable', 'collection_condition', 'validations'])
              }}
              disabled={fieldTypeReadOnly}
            >
              <SelectTrigger id="cfd-field-type" aria-invalid={!!errors.field_type || undefined}>
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                {fieldTypeItems.map((o) => (
                  <SelectItem key={o.value} value={o.value}>
                    {o.label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          )}
        />
        {fieldTypeReadOnly && (
          <span className="text-xs text-muted-foreground">
            {t('admin.fields.custom_field_definition.field_type.read_only_help')}
          </span>
        )}
        <FieldError errors={[errors.field_type]} />
      </Field>

      <SwitchRow
        form={form}
        name="storefront_visible"
        id="cfd-storefront-visible"
        label={t('admin.fields.custom_field_definition.storefront_visible.label')}
        onChange={(checked) => {
          // Shoppers can only fill in a field they can see.
          if (!checked) form.setValue('storefront_writable', false)
        }}
      />
      {writableResourceTypes.has(resourceType) && (
        <SwitchRow
          form={form}
          name="storefront_writable"
          id="cfd-storefront-writable"
          label={t('admin.fields.custom_field_definition.storefront_writable.label')}
          help={t(
            `admin.fields.custom_field_definition.storefront_writable.${
              WRITABLE_HELP_KEYS[resourceType] ?? 'help_customer'
            }`,
          )}
          disabled={!storefrontVisible || !fieldTypeSupportsStorefrontWritable(fieldType)}
          error={errors.storefront_writable}
        />
      )}
      <SwitchRow
        form={form}
        name="searchable"
        id="cfd-searchable"
        label={t('admin.fields.custom_field_definition.searchable.label')}
        help={t('admin.fields.custom_field_definition.searchable.help')}
        disabled={!searchableSupported}
        error={errors.searchable}
      />
      <SwitchRow
        form={form}
        name="sortable"
        id="cfd-sortable"
        label={t('admin.fields.custom_field_definition.sortable.label')}
        help={t('admin.fields.custom_field_definition.sortable.help')}
        disabled={!sortableSupported}
        error={errors.sortable}
      />
      <SwitchRow
        form={form}
        name="collection_condition"
        id="cfd-collection-condition"
        label={t('admin.fields.custom_field_definition.collection_condition.label')}
        help={t('admin.fields.custom_field_definition.collection_condition.help')}
        disabled={!collectionConditionSupported}
        error={errors.collection_condition}
      />

      <ValidationRulesFields form={form} />
      <DeveloperFields form={form} />
    </div>
  )
}

/**
 * The namespace and key, closed by default: only integrations use them. An
 * error on either opens the section, so a refused save never hides its reason,
 * and it stays open once the error clears: that happens while someone types.
 */
function DeveloperFields({ form }: { form: UseFormReturn<CustomFieldDefinitionFormValues> }) {
  const { t } = useTranslation()
  const { errors } = form.formState
  const [expanded, setExpanded] = useState(false)
  const invalid = !!errors.namespace || !!errors.key
  const open = expanded || invalid
  const prefix = 'admin.fields.custom_field_definition'

  useEffect(() => {
    if (invalid) setExpanded(true)
  }, [invalid])

  return (
    <Collapsible
      open={open}
      onOpenChange={setExpanded}
      className="border-border-subtle border-t pt-4"
    >
      <CollapsibleTrigger className="flex items-center gap-1 font-medium text-base">
        <ChevronRightIcon
          className={cn(
            'size-4 text-muted-foreground transition-transform duration-200 ease-out motion-reduce:transition-none',
            open && 'rotate-90',
          )}
        />
        {t(`${prefix}.developer_section`)}
      </CollapsibleTrigger>
      {/* Mounted while closed, so a refused save can focus the field at fault. */}
      <CollapsibleContent keepMounted>
        <div className="flex flex-col gap-3 pt-3">
          <FieldDescription>{t(`${prefix}.developer_section_help`)}</FieldDescription>
          <div className="grid grid-cols-3 gap-3">
            <Field className="col-span-1">
              <FieldLabel htmlFor="cfd-namespace">{t(`${prefix}.namespace.label`)}</FieldLabel>
              <Input
                id="cfd-namespace"
                placeholder={t(`${prefix}.namespace.placeholder`)}
                aria-invalid={!!errors.namespace || undefined}
                {...form.register('namespace')}
              />
              <FieldError errors={[errors.namespace]} />
            </Field>
            <Field className="col-span-2">
              <FieldLabel htmlFor="cfd-key">{t(`${prefix}.key.label`)}</FieldLabel>
              <Input
                id="cfd-key"
                placeholder={t(`${prefix}.key.placeholder`)}
                aria-invalid={!!errors.key || undefined}
                {...form.register('key')}
              />
              <FieldError errors={[errors.key]} />
            </Field>
          </div>
        </div>
      </CollapsibleContent>
    </Collapsible>
  )
}

/** The `validations` rules, showing only those the chosen field type takes. */
function ValidationRulesFields({ form }: { form: UseFormReturn<CustomFieldDefinitionFormValues> }) {
  const { t } = useTranslation()
  const { errors } = form.formState
  const fieldType = form.watch('field_type')
  const boundKind = fieldTypeBoundKind(fieldType)
  const choices = useFieldArray({ control: form.control, name: 'validations.choices' })
  const prefix = 'admin.fields.custom_field_definition.validations'

  return (
    <div className="flex flex-col gap-4 border-t pt-4">
      <div className="flex flex-col gap-1">
        <h3 className="text-sm font-medium">{t(`${prefix}.title`)}</h3>
        <FieldDescription>{t(`${prefix}.help`)}</FieldDescription>
      </div>
      {errors.validations?.message && (
        <p className="text-sm text-destructive" role="alert">
          {errors.validations.message}
        </p>
      )}

      <SwitchRow
        form={form}
        name="validations.required"
        id="cfd-required"
        label={t(`${prefix}.required.label`)}
        help={t(`${prefix}.required.help`)}
      />

      {boundKind && (
        <div className="grid grid-cols-2 gap-3">
          {(['min', 'max'] as const).map((bound) => (
            <Field key={bound}>
              <FieldLabel htmlFor={`cfd-${bound}`}>
                {t(`${prefix}.${bound}.${boundKind}`)}
              </FieldLabel>
              {boundKind === 'date' || boundKind === 'date_time' ? (
                <Controller
                  name={`validations.${bound}`}
                  control={form.control}
                  render={({ field }) => (
                    <StoreDatePicker
                      id={`cfd-${bound}`}
                      inline
                      includeTime={boundKind === 'date_time'}
                      value={field.value || null}
                      onChange={(value) => field.onChange(value ?? '')}
                    />
                  )}
                />
              ) : (
                <Input
                  id={`cfd-${bound}`}
                  type="number"
                  min={boundKind === 'length' ? 0 : undefined}
                  step={boundKind === 'length' ? 1 : 'any'}
                  {...form.register(`validations.${bound}`)}
                />
              )}
            </Field>
          ))}
        </div>
      )}

      {boundKind === 'length' && (
        <Field>
          <FieldLabel htmlFor="cfd-regex">{t(`${prefix}.regex.label`)}</FieldLabel>
          <Input
            id="cfd-regex"
            className="font-mono"
            spellCheck={false}
            autoComplete="off"
            {...form.register('validations.regex')}
          />
          <FieldDescription>{t(`${prefix}.regex.help`)}</FieldDescription>
        </Field>
      )}

      {fieldType === 'choice' && (
        <>
          <Field>
            <FieldLabel>{t(`${prefix}.choices.label`)}</FieldLabel>
            <div className="flex flex-col gap-2">
              {choices.fields.map((choice, index) => (
                <div key={choice.id} className="flex items-start gap-2">
                  <div className="flex flex-1 flex-col gap-1">
                    <Input
                      aria-label={t(`${prefix}.choices.value`)}
                      placeholder={t(`${prefix}.choices.value`)}
                      aria-invalid={!!errors.validations?.choices?.[index]?.value || undefined}
                      {...form.register(`validations.choices.${index}.value`)}
                    />
                    <FieldError errors={[errors.validations?.choices?.[index]?.value]} />
                  </div>
                  <Input
                    className="flex-1"
                    aria-label={t(`${prefix}.choices.choice_label`)}
                    placeholder={t(`${prefix}.choices.choice_label`)}
                    {...form.register(`validations.choices.${index}.label`)}
                  />
                  <Button
                    type="button"
                    variant="ghost"
                    size="icon-sm"
                    aria-label={t(`${prefix}.choices.remove`)}
                    onClick={() => choices.remove(index)}
                  >
                    <Trash2Icon className="size-4" />
                  </Button>
                </div>
              ))}
              <div>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  onClick={() => choices.append({ value: '', label: '' })}
                >
                  <PlusIcon className="size-4" />
                  {t(`${prefix}.choices.add`)}
                </Button>
              </div>
            </div>
            <FieldError
              errors={[errors.validations?.choices?.root ?? errors.validations?.choices]}
            />
          </Field>

          <SwitchRow
            form={form}
            name="validations.multiple"
            id="cfd-multiple"
            label={t(`${prefix}.multiple.label`)}
            help={t(`${prefix}.multiple.help`)}
            onChange={(checked) => checked && form.setValue('sortable', false)}
          />
        </>
      )}
    </div>
  )
}

/** A labelled switch for one boolean of the definition. */
function SwitchRow({
  form,
  name,
  id,
  label,
  help,
  disabled,
  error,
  onChange,
}: {
  form: UseFormReturn<CustomFieldDefinitionFormValues>
  name:
    | 'storefront_visible'
    | 'storefront_writable'
    | 'searchable'
    | 'sortable'
    | 'collection_condition'
    | 'validations.required'
    | 'validations.multiple'
  id: string
  label: string
  help?: string
  disabled?: boolean
  error?: FieldErrorType
  onChange?: (checked: boolean) => void
}) {
  return (
    <Field>
      <div className="flex items-start justify-between gap-4">
        <div className="flex flex-col gap-1">
          <FieldLabel htmlFor={id} className="cursor-pointer">
            {label}
          </FieldLabel>
          {help && <span className="text-xs text-muted-foreground">{help}</span>}
        </div>
        <Controller
          name={name}
          control={form.control}
          render={({ field }) => (
            <Switch
              id={id}
              checked={!!field.value}
              disabled={disabled}
              onCheckedChange={(checked) => {
                field.onChange(checked)
                onChange?.(checked)
              }}
            />
          )}
        />
      </div>
      {error && <FieldError errors={[error]} />}
    </Field>
  )
}
