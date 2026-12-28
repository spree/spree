import i18n from 'i18next'
import { z } from 'zod/v4'

/** A staff or seller role: the fields both role editors share. */
export const roleSchema = z.object({
  name: z.string().min(1, { error: () => i18n.t('admin.roles.validation.name_required') }),
  description: z.string(),
  permissions: z.array(z.string()),
})

export type RoleFormValues = z.infer<typeof roleSchema>

export const ROLE_DEFAULTS: RoleFormValues = { name: '', description: '', permissions: [] }
