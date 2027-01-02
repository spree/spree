import { useQuery } from '@tanstack/react-query'
import i18n from 'i18next'
import { adminClient } from '../client'
import { useResourceKey } from '../lib/query-keys'
import { useResourceMutation } from './use-resource-mutation'

/**
 * The records that have a timeline, each with the Admin API resource it is
 * nested under and what its entries expand. Embedding the timeline on another
 * record's page starts with an entry here.
 */
const ACTIVITY_SUBJECTS = {
  order: {
    resource: 'orders',
    client: () => adminClient.orders.activities,
    expand: ['actor', 'order_change.actions.variant'],
  },
  customer: {
    resource: 'customers',
    client: () => adminClient.customers.activities,
    expand: ['actor'],
  },
} as const

export type ActivitySubjectType = keyof typeof ACTIVITY_SUBJECTS

function activitiesKey(subjectType: ActivitySubjectType, subjectId: string) {
  return [ACTIVITY_SUBJECTS[subjectType].resource, subjectId, 'activities']
}

export function useActivities(subjectType: ActivitySubjectType, subjectId: string, page: number) {
  const subject = ACTIVITY_SUBJECTS[subjectType]
  return useQuery({
    queryKey: useResourceKey(subject.resource, subjectId, 'activities', page),
    queryFn: () =>
      subject.client().list(subjectId, { page, limit: 25, expand: [...subject.expand] }),
    enabled: !!subjectId,
  })
}

// A comment changes nothing else on its record, so only the timeline reloads.

export function useCreateComment(subjectType: ActivitySubjectType, subjectId: string) {
  return useResourceMutation({
    mutationFn: (body: string) =>
      ACTIVITY_SUBJECTS[subjectType].client().create(subjectId, { body }),
    invalidate: [activitiesKey(subjectType, subjectId)],
    successMessage: false,
    showValidationErrors: true,
  })
}

export function useUpdateComment(subjectType: ActivitySubjectType, subjectId: string) {
  return useResourceMutation({
    mutationFn: ({ id, body }: { id: string; body: string }) =>
      ACTIVITY_SUBJECTS[subjectType].client().update(subjectId, id, { body }),
    invalidate: [activitiesKey(subjectType, subjectId)],
    successMessage: false,
    showValidationErrors: true,
  })
}

export function useDeleteComment(subjectType: ActivitySubjectType, subjectId: string) {
  return useResourceMutation({
    mutationFn: (id: string) => ACTIVITY_SUBJECTS[subjectType].client().delete(subjectId, id),
    invalidate: [activitiesKey(subjectType, subjectId)],
    successMessage: i18n.t('admin.components.activity_timeline.comment_deleted'),
  })
}
