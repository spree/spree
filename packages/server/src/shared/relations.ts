import { defineRelationsPart } from 'drizzle-orm'
import { notDeleted } from '../db/columns'
import type * as schema from '../db/schema'

export const sharedRelations = (tables: typeof schema) =>
  defineRelationsPart(tables, (r) => ({
    customFieldChoiceTranslations: {
      customFieldChoice: r.one.customFieldChoices({
        from: r.customFieldChoiceTranslations.customFieldChoiceId,
        to: r.customFieldChoices.id,
      }),
    },
    customFieldChoices: {
      customFieldDefinition: r.one.customFieldDefinitions({
        from: r.customFieldChoices.customFieldDefinitionId,
        to: r.customFieldDefinitions.id,
      }),
      translations: r.many.customFieldChoiceTranslations({
        from: r.customFieldChoices.id,
        to: r.customFieldChoiceTranslations.customFieldChoiceId,
      }),
    },
    customFieldDefinitionTranslations: {
      customFieldDefinition: r.one.customFieldDefinitions({
        from: r.customFieldDefinitionTranslations.customFieldDefinitionId,
        to: r.customFieldDefinitions.id,
      }),
    },
    customFieldDefinitions: {
      store: r.one.stores({
        from: r.customFieldDefinitions.storeId,
        to: r.stores.id,
        where: notDeleted,
      }),
      choices: r.many.customFieldChoices({
        from: r.customFieldDefinitions.id,
        to: r.customFieldChoices.customFieldDefinitionId,
      }),
      productTypeCustomFieldDefinitions: r.many.productTypeCustomFieldDefinitions({
        from: r.customFieldDefinitions.id,
        to: r.productTypeCustomFieldDefinitions.customFieldDefinitionId,
      }),
      translations: r.many.customFieldDefinitionTranslations({
        from: r.customFieldDefinitions.id,
        to: r.customFieldDefinitionTranslations.customFieldDefinitionId,
      }),
      customFields: r.many.customFields({
        from: r.customFieldDefinitions.id,
        to: r.customFields.customFieldDefinitionId,
      }),
    },
    customFieldTranslations: {
      customField: r.one.customFields({
        from: r.customFieldTranslations.customFieldId,
        to: r.customFields.id,
      }),
    },
    customFields: {
      customFieldDefinition: r.one.customFieldDefinitions({
        from: r.customFields.customFieldDefinitionId,
        to: r.customFieldDefinitions.id,
      }),
      translations: r.many.customFieldTranslations({
        from: r.customFields.id,
        to: r.customFieldTranslations.customFieldId,
      }),
    },
    externalReferences: {
      store: r.one.stores({
        from: r.externalReferences.storeId,
        to: r.stores.id,
        where: notDeleted,
      }),
    },
    files: {},
  }))
