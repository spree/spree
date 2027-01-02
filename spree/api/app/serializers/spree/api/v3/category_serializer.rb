module Spree
  module Api
    module V3
      class CategorySerializer < BaseSerializer
        typelize name: :string, permalink: :string, depth: :number,
                 position: [:number, comment: 'The 0-based place among its siblings, in the order the merchant set.'],
                 meta_title: [:string, nullable: true], meta_description: [:string, nullable: true], meta_keywords: [:string, nullable: true],
                 parent_id: [:string, nullable: true], children_count: :number,
                 description: :string, description_html: :string,
                 image_url: [:string, nullable: true], square_image_url: [:string, nullable: true],
                 is_root: :boolean, is_child: :boolean, is_leaf: :boolean

        attributes :name, :permalink

        attribute :position, &:sibling_index

        attributes :depth,
                   :meta_title, :meta_description, :meta_keywords,
                   :children_count

        prefixed_id_attributes :parent

        attribute :description do |category|
          Spree::RichTextHelper.to_plain_text(category.description)
        end

        attributes :description_html

        attribute :image_url do |category|
          image_url_for(category.image)
        end

        attribute :square_image_url do |category|
          image_url_for(category.square_image)
        end

        attribute :is_root, &:root?

        attribute :is_child, &:child?

        attribute :is_leaf, &:leaf?

        # Conditional associations
        # Note: We pass empty expand to nested categories to prevent infinite recursion
        # (e.g., ancestors trying to load their own ancestors)
        one :parent,
            resource: proc { Spree.api.category_serializer },
            if: proc { expand?('parent') }

        # A shown category's parent and ancestors are shown too; its children
        # may not be (Spree::Category.published_on).
        many :children,
             proc { |children| children.select { |child| Spree::Current.storefront_category_ids.include?(child.id) } },
             resource: proc { Spree.api.category_serializer },
             if: proc { expand?('children') }

        many :ancestors,
             proc { |ancestors| ancestors.preload_associations_lazily },
             resource: proc { Spree.api.category_serializer },
             if: proc { expand?('ancestors') }

        expandable_custom_fields
      end
    end
  end
end
