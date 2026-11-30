import type { Category } from '@spree/admin-sdk'
import { RecordMetadataCard, ResourceCombobox } from '@spree/dashboard-core'
import {
  Card,
  CardContent,
  CardHeader,
  CardTitle,
  Field,
  FieldError,
  FieldGroup,
  FieldLabel,
  Input,
  Item,
  Textarea,
} from '@spree/dashboard-ui'
import { Link, useParams } from '@tanstack/react-router'
import type { UseFormReturn } from 'react-hook-form'
import { Controller } from 'react-hook-form'
import { useTranslation } from 'react-i18next'
import { categoryAutocompleteProps } from '../../../hooks/use-categories'
import type { CategoryFormValues } from '../../../schemas/category'
import {
  CustomFieldsInlineCard,
  FormBackedCustomFieldsProvider,
} from '../custom-fields/custom-fields-inline'
import { MediaRichTextEditor } from '../media-rich-text-editor'
import { PublishingCard } from '../publishing-card'
import { ResourceImageField } from '../resource-image-field'
import { ResourceTranslationsCard } from '../translations/resource-translations-card'
import { CategoryProductsCard } from './category-products-card'

// Build the parent-picker filter for the edited category: a category can't be
// its own parent. On create (`category` undefined) every option is selectable.
function excludeSelf(category?: Category) {
  if (!category) return undefined
  return (option: Category) => option.id !== category.id
}

// The shared full-page category form body, split into the two ResourceLayout
// columns. `category` is present on edit (drives image previews + the products
// panel); absent on create. Rendered directly as JSX by the routes —
// `<CategoryMain />` / `<CategorySidebar />` — like every other detail page.

export function CategoryMain({
  form,
  category,
}: {
  form: UseFormReturn<CategoryFormValues>
  category?: Category
}) {
  const { t } = useTranslation()
  const { errors } = form.formState

  return (
    <>
      <Card>
        <CardContent>
          <FieldGroup>
            <Field>
              <FieldLabel htmlFor="category-name">{t('admin.fields.name.label')}</FieldLabel>
              <Input
                id="category-name"
                aria-invalid={!!errors.name || undefined}
                {...form.register('name')}
              />
              <FieldError errors={[errors.name]} />
            </Field>

            <Field>
              <FieldLabel htmlFor="category-description">
                {t('admin.fields.description.label')}
              </FieldLabel>
              <Controller
                control={form.control}
                name="description"
                render={({ field }) => (
                  <MediaRichTextEditor
                    id="category-description"
                    ariaLabel={t('admin.fields.description.label')}
                    value={field.value}
                    onChange={field.onChange}
                  />
                )}
              />
              <FieldError errors={[errors.description]} />
            </Field>
          </FieldGroup>
        </CardContent>
      </Card>

      <CategoryProductsCard categoryId={category?.id} />

      {category && (
        <>
          <ResourceTranslationsCard resourceType="category" resourceId={category.id} />
          {/*
            Form-backed: custom field values ride along in the category form and
            persist on the page's Save.
          */}
          <FormBackedCustomFieldsProvider form={form} resourceType="category">
            <CustomFieldsInlineCard />
          </FormBackedCustomFieldsProvider>
          <RecordMetadataCard
            metadata={category.metadata}
            externalReferences={category.external_references}
          />
        </>
      )}
    </>
  )
}

export function CategorySidebar({
  form,
  category,
}: {
  form: UseFormReturn<CategoryFormValues>
  category?: Category
}) {
  const { t } = useTranslation()
  const { storeId } = useParams({ strict: false })
  const { errors } = form.formState
  // A parent that is not live on a channel hides this category there, as saved.
  const hidingParents = new Map(
    (category?.publications ?? []).map((publication) => [
      publication.channel_id,
      publication.hidden_by_ancestor_id,
    ]),
  )

  return (
    <>
      <PublishingCard
        form={form}
        name="publications"
        seed={category ? undefined : 'active'}
        translationNamespace="admin.categories"
        hiddenReason={(channelId) => {
          const parentId = hidingParents.get(channelId)
          if (!parentId || !storeId) return null
          return (
            <>
              {t('admin.categories.publishing.hidden_by_parent')}{' '}
              <Link
                to="/$storeId/products/categories/$categoryId"
                params={{ storeId, categoryId: parentId }}
                className="underline underline-offset-2 hover:text-foreground"
              >
                {t('admin.categories.publishing.view_parent')}
              </Link>
            </>
          )
        }}
      />
      <Card>
        <CardHeader>
          <CardTitle>{t('admin.categories.images.title')}</CardTitle>
        </CardHeader>
        <CardContent className="flex flex-col gap-6">
          <ResourceImageField
            form={form}
            kind="image"
            serverUrl={category?.image_url ?? null}
            translationNamespace="admin.categories"
          />
          <ResourceImageField
            form={form}
            kind="square_image"
            serverUrl={category?.square_image_url ?? null}
            square
            translationNamespace="admin.categories"
          />
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>{t('admin.categories.navigation.title')}</CardTitle>
        </CardHeader>
        <CardContent>
          <Field>
            <FieldLabel>{t('admin.categories.fields.parent.label')}</FieldLabel>
            <Controller
              control={form.control}
              name="parent_id"
              render={({ field }) => (
                <ResourceCombobox<Category>
                  {...categoryAutocompleteProps('category-parent-picker')}
                  value={field.value ?? undefined}
                  onChange={(id) => field.onChange(id ?? null)}
                  placeholder={t('admin.categories.fields.parent.placeholder')}
                  // A category can't be its own parent — hide it from the picker.
                  filterOption={excludeSelf(category)}
                />
              )}
            />
            <FieldError errors={[errors.parent_id]} />
          </Field>
        </CardContent>
      </Card>

      <CategorySEOCard form={form} />
    </>
  )
}

function CategorySEOCard({ form }: { form: UseFormReturn<CategoryFormValues> }) {
  const { t } = useTranslation()
  const { errors } = form.formState
  const name = form.watch('name')
  const permalink = form.watch('permalink')
  const metaTitle = form.watch('meta_title')
  const metaDescription = form.watch('meta_description')

  const previewTitle = metaTitle || name || ''
  const previewSlug = permalink || t('admin.categories.seo.preview_slug_placeholder')

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.categories.seo.title')}</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        <Item variant="outline" className="flex-col items-stretch gap-1">
          <p className="truncate text-base font-medium text-blue-700">{previewTitle}</p>
          <p className="truncate text-xs text-green-700">example.com/t/{previewSlug}</p>
          {metaDescription && (
            <p className="line-clamp-2 text-xs text-muted-foreground">{metaDescription}</p>
          )}
        </Item>

        <Field>
          <FieldLabel htmlFor="category-permalink">{t('admin.fields.slug.label')}</FieldLabel>
          <Input
            id="category-permalink"
            aria-invalid={!!errors.permalink || undefined}
            {...form.register('permalink')}
          />
          <FieldError errors={[errors.permalink]} />
        </Field>
        <Field>
          <FieldLabel htmlFor="category-meta-title">
            {t('admin.fields.meta_title.label')}
          </FieldLabel>
          <Input
            id="category-meta-title"
            aria-invalid={!!errors.meta_title || undefined}
            {...form.register('meta_title')}
          />
          <FieldError errors={[errors.meta_title]} />
        </Field>
        <Field>
          <FieldLabel htmlFor="category-meta-description">
            {t('admin.fields.meta_description.label')}
          </FieldLabel>
          <Textarea
            id="category-meta-description"
            rows={3}
            aria-invalid={!!errors.meta_description || undefined}
            {...form.register('meta_description')}
          />
          <FieldError errors={[errors.meta_description]} />
        </Field>
      </CardContent>
    </Card>
  )
}
