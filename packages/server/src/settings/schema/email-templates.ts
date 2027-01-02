import { ID_PREFIXES } from '@spree/core'
import { index, snakeCase, text, timestamp, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import {
  ACTOR_TYPES,
  type Actor,
  polymorphicId,
  prefixedId,
  timestamps,
  typeName,
} from '../../db/columns'

export const emailTemplates = snakeCase.table(
  'spree_email_templates',
  {
    id: prefixedId(ID_PREFIXES.email_template).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    key: varchar().notNull(),
    status: varchar({ enum: ['published', 'reverted'] }).notNull(),
    locale: varchar().notNull(),
    subject: text(),
    body: text().notNull(),
    baseSubject: text(),
    baseBody: text().notNull(),
    publishedByType: typeName<Actor>(),
    publishedById: polymorphicId(ACTOR_TYPES),
    revertedByType: typeName<Actor>(),
    revertedById: polymorphicId(ACTOR_TYPES),
    publishedAt: timestamp().notNull(),
    revertedAt: timestamp(),
    ...timestamps,
  },
  (t) => [
    index().on(t.publishedByType, t.publishedById),
    index().on(t.revertedByType, t.revertedById),
    index().on(t.status),
    uniqueIndex().on(t.storeId, t.key, t.locale),
  ],
)

export type EmailTemplate = typeof emailTemplates.$inferSelect
export type EmailTemplateId = EmailTemplate['id']

/** Changes to a template that are not published yet. */
export const emailTemplateDrafts = snakeCase.table(
  'spree_email_template_drafts',
  {
    id: prefixedId(ID_PREFIXES.email_template_draft).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    key: varchar().notNull(),
    locale: varchar().notNull(),
    subject: text(),
    body: text().notNull(),
    baseSubject: text(),
    baseBody: text().notNull(),
    updatedByType: typeName<Actor>(),
    updatedById: polymorphicId(ACTOR_TYPES),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.storeId, t.key, t.locale), index().on(t.updatedByType, t.updatedById)],
)

export type EmailTemplateDraft = typeof emailTemplateDrafts.$inferSelect
export type EmailTemplateDraftId = EmailTemplateDraft['id']

/** An earlier version of a template. */
export const emailTemplateRevisions = snakeCase.table(
  'spree_email_template_revisions',
  {
    id: prefixedId(ID_PREFIXES.email_template_revision).primaryKey(),
    emailTemplateId: prefixedId(ID_PREFIXES.email_template).notNull(),
    subject: text(),
    body: text().notNull(),
    publishedByType: typeName<Actor>(),
    publishedById: polymorphicId(ACTOR_TYPES),
    createdAt: timestamp().notNull(),
  },
  (t) => [
    index().on(t.emailTemplateId, t.createdAt),
    index().on(t.publishedByType, t.publishedById),
  ],
)

export type EmailTemplateRevision = typeof emailTemplateRevisions.$inferSelect
export type EmailTemplateRevisionId = EmailTemplateRevision['id']
