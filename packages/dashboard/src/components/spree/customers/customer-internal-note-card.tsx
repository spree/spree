import type { Customer } from '@spree/admin-sdk'
import { NoteCard } from '@spree/dashboard-ui'
import { useTranslation } from 'react-i18next'
import { useUpdateCustomer } from '../../../hooks/use-customers'

export function CustomerInternalNoteCard({ customer }: { customer: Customer }) {
  const { t } = useTranslation()
  const mutation = useUpdateCustomer(customer.id)

  return (
    <NoteCard
      title={t('admin.pages.customers.detail.section_internal_note')}
      value={customer.internal_note_html ?? ''}
      richText
      pending={mutation.isPending}
      onSave={(note, saved) => mutation.mutate({ internal_note: note }, { onSuccess: saved })}
    />
  )
}
