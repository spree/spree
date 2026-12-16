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
  DatePicker,
  Field,
  FieldError,
  Input,
  RichTextEditor,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Switch,
  Textarea,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
  useComboboxAnchor,
} from '@spree/dashboard-ui'
import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import {
  type CustomFieldRules,
  choiceLabel,
  isBlankCustomFieldValue,
} from '../lib/custom-field-values'
import { StoreDatePicker } from './store-date-picker'

/**
 * One custom field in a form: its label, its input and its error. A switch
 * sits to the right of its label (`beside`), because the vertical `Field`
 * would stretch it across the row.
 */
export function CustomFieldRowLayout({
  label,
  beside,
  error,
  children,
}: {
  label: ReactNode
  beside?: boolean
  error?: ReactNode
  children: ReactNode
}) {
  return (
    <Field>
      {beside ? (
        <div className="flex items-center justify-between gap-4">
          {label}
          {children}
        </div>
      ) : (
        <>
          {label}
          {children}
        </>
      )}
      {error && <FieldError>{error}</FieldError>}
    </Field>
  )
}

/**
 * The asterisk beside a field that must be filled in. `hint` says why, and
 * opens on focus as well as hover.
 */
export function CustomFieldRequiredMarker({ hint }: { hint: string }) {
  return (
    <Tooltip>
      <TooltipTrigger asChild>
        <button
          type="button"
          aria-label={hint}
          className="cursor-help rounded-sm text-muted-foreground"
        >
          *
        </button>
      </TooltipTrigger>
      <TooltipContent>{hint}</TooltipContent>
    </Tooltip>
  )
}

export interface CustomFieldInputProps {
  /** DOM id, for the field's `<label htmlFor>`. */
  id: string
  ariaLabel: string
  /** The field's type, and for a choice its options and whether it takes several. */
  field: CustomFieldRules
  invalid?: boolean
  value: unknown
  onChange: (value: unknown) => void
  /**
   * IANA zone a date-time is picked in. Defaults to the store's; a panel with
   * no store provider passes the zone it reads dates in.
   */
  timezone?: string
  /** Opens the calendar in place: inside a sheet a popover can fail to open. */
  inlineDatePicker?: boolean
}

/**
 * The input for one custom field value, picked by the field's type. A
 * controlled input holding the typed value the API stores (a number, a
 * boolean, an ISO date, a list for a choice of several); `null` clears it.
 */
export function CustomFieldInput({
  id,
  ariaLabel,
  field,
  invalid,
  value,
  onChange,
  timezone,
  inlineDatePicker,
}: CustomFieldInputProps) {
  switch (field.field_type) {
    case 'short_text':
      return (
        <Input
          id={id}
          aria-label={ariaLabel}
          value={(value as string | null | undefined) ?? ''}
          onChange={(e) => onChange(e.target.value)}
        />
      )
    case 'long_text':
      return (
        <Textarea
          id={id}
          aria-label={ariaLabel}
          rows={4}
          value={(value as string | null | undefined) ?? ''}
          onChange={(e) => onChange(e.target.value)}
        />
      )
    case 'rich_text':
      return (
        <RichTextEditor
          id={id}
          ariaLabel={ariaLabel}
          value={(value as string | null | undefined) ?? ''}
          onChange={(html: string) => onChange(html)}
        />
      )
    case 'number':
      return (
        <Input
          id={id}
          aria-label={ariaLabel}
          type="number"
          step="any"
          value={value == null ? '' : String(value)}
          onChange={(e) => {
            const v = e.target.value
            if (v === '') {
              onChange(null)
              return
            }
            // `<input type="number">` sanitizes invalid input to "" in most
            // browsers, but Safari and some locale-quirk paths can yield a
            // non-empty unparseable string ("1,5" in de-DE). Coercing with
            // Number() there produces NaN, which would flow into form state and
            // the API. Hold the previous value instead so a transient bad
            // keystroke can't corrupt state; backspacing to "" falls to null.
            const parsed = Number(v)
            if (Number.isNaN(parsed)) return
            onChange(parsed)
          }}
        />
      )
    case 'boolean':
      return (
        <Switch
          id={id}
          aria-label={ariaLabel}
          checked={Boolean(value)}
          onCheckedChange={(checked) => onChange(checked)}
        />
      )
    case 'json':
      return (
        <Textarea
          id={id}
          aria-label={ariaLabel}
          rows={6}
          className="font-mono text-xs"
          value={
            value == null ? '' : typeof value === 'string' ? value : JSON.stringify(value, null, 2)
          }
          onChange={(e) => onChange(e.target.value)}
          onBlur={(e) => {
            // Normalize on blur (no persistence): parse JSON so the draft holds
            // the canonical value the API expects. Leave an unparseable string
            // as-is — Save will surface the server's validation error.
            const raw = e.target.value.trim()
            if (!raw) {
              onChange(null)
              return
            }
            try {
              onChange(JSON.parse(raw))
            } catch {
              onChange(raw)
            }
          }}
        />
      )
    case 'date':
    case 'date_time': {
      const picker = {
        id,
        inline: inlineDatePicker,
        includeTime: field.field_type === 'date_time',
        value: (value as string | null | undefined) ?? null,
        onChange,
      }
      return timezone ? (
        <DatePicker {...picker} timezone={timezone} />
      ) : (
        <StoreDatePicker {...picker} />
      )
    }
    case 'choice':
      return field.validations?.multiple ? (
        <MultipleChoiceInput
          id={id}
          field={field}
          value={
            Array.isArray(value)
              ? value.map(String)
              : isBlankCustomFieldValue(value)
                ? []
                : [String(value)]
          }
          onChange={(next) => onChange(next.length > 0 ? next : null)}
        />
      ) : (
        <SingleChoiceInput
          id={id}
          ariaLabel={ariaLabel}
          field={field}
          invalid={invalid}
          value={isBlankCustomFieldValue(value) ? '' : String(value)}
          onChange={(next) => onChange(next || null)}
        />
      )
    default:
      return null
  }
}

function SingleChoiceInput({
  id,
  ariaLabel,
  field,
  invalid,
  value,
  onChange,
}: {
  id: string
  ariaLabel: string
  field: CustomFieldRules
  invalid?: boolean
  value: string
  onChange: (value: string) => void
}) {
  const { t } = useTranslation()
  // A stored value whose choice was removed stays listed, shown raw, until changed.
  const items = [
    { value: '', label: t('admin.common.none') },
    ...choiceItems(field, value ? [value] : []),
  ]

  return (
    <Select items={items} value={value} onValueChange={(next) => onChange(String(next ?? ''))}>
      <SelectTrigger id={id} aria-label={ariaLabel} aria-invalid={invalid || undefined}>
        <SelectValue />
      </SelectTrigger>
      <SelectContent>
        {items.map((item) => (
          <SelectItem key={item.value} value={item.value}>
            {item.label}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  )
}

function MultipleChoiceInput({
  id,
  field,
  value,
  onChange,
}: {
  id: string
  field: CustomFieldRules
  value: string[]
  onChange: (value: string[]) => void
}) {
  const { t } = useTranslation()
  const anchorRef = useComboboxAnchor()
  const items = choiceItems(field, value).map((item) => item.value)
  const labelFor = (choice: string) => choiceLabel(field, choice)

  return (
    <Combobox
      multiple
      items={items}
      value={value}
      onValueChange={(next: string[]) => onChange(next)}
      itemToStringLabel={(choice: string | null) => (choice ? labelFor(choice) : '')}
      itemToStringValue={(choice: string | null) => choice ?? ''}
    >
      <ComboboxChips ref={anchorRef}>
        <ComboboxValue>
          {(selected: string[]) =>
            selected.map((choice) => <ComboboxChip key={choice}>{labelFor(choice)}</ComboboxChip>)
          }
        </ComboboxValue>
        <ComboboxChipsInput id={id} placeholder={t('admin.components.custom_field_input.choose')} />
      </ComboboxChips>
      <ComboboxContent anchor={anchorRef}>
        <ComboboxEmpty>{t('admin.components.custom_field_input.no_choices')}</ComboboxEmpty>
        <ComboboxList>
          {(choice: string) => (
            <ComboboxItem key={choice} value={choice}>
              {labelFor(choice)}
            </ComboboxItem>
          )}
        </ComboboxList>
      </ComboboxContent>
    </Combobox>
  )
}

/** The field's choices, plus any stored value no longer among them. */
function choiceItems(field: CustomFieldRules, selected: string[]) {
  const choices = field.validations?.choices ?? []
  const removed = selected.filter((choice) => !choices.some((option) => option.value === choice))
  return [...choices, ...removed.map((choice) => ({ value: choice, label: choice }))]
}
