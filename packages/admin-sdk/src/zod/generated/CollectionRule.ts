// This file is auto-generated. Do not edit directly.
import { z } from 'zod';
import { COLLECTION_RULE_MATCH_POLICIES } from '@spree/sdk-core';

export const CollectionRuleSchema = z.object({
  id: z.string(),
  match_policy: z.enum(COLLECTION_RULE_MATCH_POLICIES),
  value: z.string().nullable(),
  preferences: z.record(z.string(), z.unknown()),
  type: z.string(),
});

export type CollectionRule = z.infer<typeof CollectionRuleSchema>;
