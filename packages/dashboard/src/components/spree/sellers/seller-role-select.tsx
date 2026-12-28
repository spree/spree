import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@spree/dashboard-ui'

export interface SellerRoleOption {
  value: string
  label: string
}

/** Picks one of a seller's roles, for a member or an invitation. */
export function SellerRoleSelect({
  options,
  value,
  onChange,
  disabled,
  id,
  ariaLabel,
  className = 'w-full',
  size,
}: {
  options: SellerRoleOption[]
  value: string | null
  onChange: (roleId: string) => void
  disabled?: boolean
  id?: string
  ariaLabel?: string
  className?: string
  size?: 'sm' | 'default'
}) {
  return (
    <Select
      items={options}
      value={value}
      onValueChange={(roleId) => roleId && onChange(roleId as string)}
      disabled={disabled}
    >
      <SelectTrigger id={id} size={size} className={className} aria-label={ariaLabel}>
        <SelectValue />
      </SelectTrigger>
      <SelectContent>
        {options.map((option) => (
          <SelectItem key={option.value} value={option.value}>
            {option.label}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  )
}
