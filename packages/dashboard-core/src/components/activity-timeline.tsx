import type { Activity } from '@spree/admin-sdk'
import {
  Button,
  cn,
  Item,
  ItemContent,
  ItemFooter,
  ItemMedia,
  Pagination,
  Section,
  SectionHeader,
  SectionTitle,
  Textarea,
  Timeline,
  TimelineCard,
  TimelineGroup,
  TimelineItem,
  Tooltip,
  TooltipContent,
  TooltipTrigger,
} from '@spree/dashboard-ui'
import { ChevronDownIcon, HistoryIcon } from '@spree/dashboard-ui/icons'
import { createContext, type FormEvent, type ReactNode, useContext, useState } from 'react'
import { useTranslation } from 'react-i18next'
import { type ActivitySubjectType, useActivities, useCreateComment } from '../hooks/use-activities'
import { useAuth } from '../hooks/use-auth'
import { type ActivityKind, findActivityKind, useActivityKinds } from '../lib/activity-registry'
import { formatStoreTime } from '../lib/formatters'
import type { Subject } from '../lib/permissions'
import { useStore } from '../providers/store-provider'
import { ActorAvatar, ActorLabel } from './actor-label'
import { Can } from './can'

interface ActivityTimelineContextValue {
  subjectType: ActivitySubjectType
  subjectId: string
  /** What a staff member must be able to update to comment here. */
  permission: (typeof Subject)[keyof typeof Subject]
}

const ActivityTimelineContext = createContext<ActivityTimelineContextValue | null>(null)

/** The timeline an entry renderer sits in, for a comment's own edits. */
export function useActivityTimeline(): ActivityTimelineContextValue {
  const context = useContext(ActivityTimelineContext)
  if (!context) throw new Error('useActivityTimeline must be used inside <ActivityTimeline>')
  return context
}

/**
 * A record's timeline — everything recorded on it, newest first and grouped by
 * day, with staff comments in between (docs/plans/6.1-order-timeline.md).
 * Embedded on any page whose record has one:
 *
 *   <ActivityTimeline subjectType="customer" subject={customer} permission={Subject.Customer} />
 *
 * `children` sit above the comment box for anyone who can update the record,
 * such as an order's change waiting to be applied.
 */
export function ActivityTimeline(props: ActivityTimelineProps) {
  // Keyed by the record: the page and a half-written comment are that
  // record's, and a cached record swaps in without unmounting its page.
  return <RecordTimeline key={`${props.subjectType}:${props.subject.id}`} {...props} />
}

interface ActivityTimelineProps {
  subjectType: ActivitySubjectType
  /** The record itself, handed to each entry's renderer. */
  subject: { id: string }
  permission: ActivityTimelineContextValue['permission']
  /** The entry that opens the record's history; without it, older steps were not recorded. */
  startKind?: string
  children?: ReactNode
}

function RecordTimeline({
  subjectType,
  subject,
  permission,
  startKind,
  children,
}: ActivityTimelineProps) {
  const { t } = useTranslation()
  const [page, setPage] = useState(1)
  const { timezone } = useStore()
  const kinds = useActivityKinds()
  const { data, isLoading, isError } = useActivities(subjectType, subject.id, page)
  const activities = data?.data ?? []
  const onLastPage = !data?.meta || data.meta.page >= data.meta.pages
  const startRecorded = !startKind || activities.some((activity) => activity.kind === startKind)

  return (
    <ActivityTimelineContext.Provider value={{ subjectType, subjectId: subject.id, permission }}>
      <Section data-testid="activity-timeline">
        <SectionHeader>
          <SectionTitle>
            <HistoryIcon />
            {t('admin.components.activity_timeline.title')}
          </SectionTitle>
        </SectionHeader>
        <Can I="update" a={permission}>
          {children}
          <CommentForm />
        </Can>
        {isLoading ? (
          <p className="text-muted-foreground text-base">{t('admin.common.loading')}</p>
        ) : isError ? (
          <p className="text-destructive text-base">
            {t('admin.components.activity_timeline.load_failed')}
          </p>
        ) : (
          <Timeline>
            {groupByDay(activities, timezone).map(([day, entries]) => (
              <TimelineGroup key={day} label={day}>
                {entries.map((activity) => (
                  <TimelineEntry
                    key={activity.id}
                    activity={activity}
                    kind={findActivityKind(kinds, activity) ?? FALLBACK_KIND}
                    subject={subject}
                    timezone={timezone}
                  />
                ))}
              </TimelineGroup>
            ))}
            {data && onLastPage && !startRecorded && (
              <p className="pl-10 text-muted-foreground text-sm">
                {t('admin.components.activity_timeline.earlier_not_recorded')}
              </p>
            )}
          </Timeline>
        )}
        {(data?.meta?.pages ?? 1) > 1 && data?.meta && (
          <Pagination meta={data.meta} onPageChange={setPage} />
        )}
      </Section>
    </ActivityTimelineContext.Provider>
  )
}

function groupByDay(activities: Activity[], timezone: string): [string, Activity[]][] {
  const days = new Map<string, Activity[]>()
  for (const activity of activities) {
    const day = formatStoreTime(activity.created_at, timezone, 'PPP')
    const entries = days.get(day)
    if (entries) entries.push(activity)
    else days.set(day, [activity])
  }
  return [...days]
}

const FALLBACK_KIND: ActivityKind = {
  kind: '',
  Summary: ({ activity }) => <>{activity.kind}</>,
}

function TimelineEntry({
  activity,
  kind,
  subject,
  timezone,
}: {
  activity: Activity
  kind: ActivityKind
  subject: unknown
  timezone: string
}) {
  const { t } = useTranslation()
  const [open, setOpen] = useState(false)
  const Icon = kind.icon
  const Details = kind.Details && (kind.hasDetails?.(activity) ?? true) ? kind.Details : undefined

  if (kind.card) {
    return (
      <TimelineCard data-kind={activity.kind}>
        <kind.Summary activity={activity} subject={subject} />
      </TimelineCard>
    )
  }

  return (
    <TimelineItem
      data-kind={activity.kind}
      icon={Icon && <Icon />}
      time={
        <Tooltip>
          <TooltipTrigger asChild>
            {/* Focusable, so the full time opens on focus as well as hover. */}
            <button type="button" className="cursor-default rounded-sm">
              <time dateTime={activity.created_at}>
                {formatStoreTime(activity.created_at, timezone, 'p')}
              </time>
            </button>
          </TooltipTrigger>
          <TooltipContent>
            {formatStoreTime(activity.created_at, timezone, 'PPpp')} ({timezone})
          </TooltipContent>
        </Tooltip>
      }
    >
      <div>
        <kind.Summary activity={activity} subject={subject} />
        {activity.actor && !kind.namesActor && (
          <span className="text-muted-foreground">
            {' · '}
            <ActorLabel actor={activity.actor} />
          </span>
        )}
        {Details && (
          <button
            type="button"
            className="ml-1 inline-flex size-5 translate-y-1 items-center justify-center rounded text-muted-foreground hover:bg-muted"
            aria-expanded={open}
            aria-label={t('admin.components.activity_timeline.show_details')}
            onClick={() => setOpen(!open)}
          >
            <ChevronDownIcon className={cn('size-4 transition-transform', open && 'rotate-180')} />
          </button>
        )}
      </div>
      {open && Details && <Details activity={activity} subject={subject} />}
    </TimelineItem>
  )
}

function CommentForm() {
  const { t } = useTranslation()
  const { user } = useAuth()
  const { subjectType, subjectId } = useActivityTimeline()
  const [body, setBody] = useState('')
  const comment = useCreateComment(subjectType, subjectId)

  function handleSubmit(event: FormEvent) {
    event.preventDefault()
    if (!body.trim()) return
    comment.mutate(body, { onSuccess: () => setBody('') })
  }

  return (
    <div className="flex flex-col gap-2">
      <Item variant="outline" className="items-start" render={<form onSubmit={handleSubmit} />}>
        <ItemMedia>
          <ActorAvatar
            actor={{
              type: 'admin_user',
              label: user?.full_name || user?.email || null,
              avatar_url: user?.avatar_url ?? null,
            }}
          />
        </ItemMedia>
        <ItemContent>
          <Textarea
            value={body}
            onChange={(event) => setBody(event.target.value)}
            placeholder={t('admin.components.activity_timeline.comment_placeholder')}
            aria-label={t('admin.components.activity_timeline.comment_placeholder')}
            rows={1}
            className="min-h-8 resize-none border-0 bg-transparent px-1 py-1.5 shadow-none focus-visible:ring-0"
          />
        </ItemContent>
        <ItemFooter className="justify-end">
          <Button type="submit" size="sm" disabled={!body.trim() || comment.isPending}>
            {t('admin.components.activity_timeline.post_comment')}
          </Button>
        </ItemFooter>
      </Item>
      <p className="text-right text-muted-foreground text-sm">
        {t('admin.components.activity_timeline.comments_staff_only')}
      </p>
    </div>
  )
}
