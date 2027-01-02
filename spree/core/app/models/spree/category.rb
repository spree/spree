# frozen_string_literal: true

require 'stringex'

module Spree
  # The hierarchical product category (formerly Spree::Taxon), on spree_categories,
  # owned directly via store_id — a parentless category is a genuine top-level node.
  # Spree::Taxon is retained as a deprecation alias until 6.3. Rule-based
  # (automatic) membership now lives on Spree::Collection.
  class Category < Spree.base_class
    include Spree::SingleStoreResource

    has_prefix_id :ctg

    include Spree::TranslatableResource
    include Spree::TranslatableResourceSlug
    include Spree::HasCustomFields
    include Spree::Metadata
    include Spree::HasExternalReferences
    include Spree::MemoizedData
    include Spree::SanitizableRichText
    include Spree::HasLibraryMedia

    MEMOIZED_METHODS = %w[cached_self_and_descendants_ids].freeze

    #
    # Magic methods
    #
    extend FriendlyId
    friendly_id :permalink, slug_column: :permalink, use: :history
    # scope: :store — each store owns an independent tree, so lft/rgt are
    # numbered per store and a move in one store never renumbers another's.
    # Safe because every category has a store_id: pre-5.6 rows are backfilled
    # from their taxonomy by spree:taxons:backfill_store_id (5.5 -> 5.6), and
    # from 5.6 on #ensure_store stamps one at creation.
    acts_as_nested_set scope: :store, dependent: :destroy, counter_cache: :children_count

    #
    # Associations
    #
    # @deprecated Read only by the 5.6 -> 6.0 upgrade task, which needs the
    #   column to find the rows it migrates. Removed in 6.3 with Spree::Taxonomy.
    belongs_to :taxonomy, class_name: 'Spree::Taxonomy', inverse_of: :taxons, optional: true, deprecated: true
    has_many :product_categories, -> { order(:position) }, class_name: 'Spree::ProductCategory', dependent: :destroy_async, inverse_of: :category
    has_many :products, through: :product_categories

    # @deprecated Use #product_categories; removed in 6.3.
    def classifications
      Spree::Deprecation.warn(
        'Spree::Category#classifications is deprecated and will be removed in Spree 6.3. Use Spree::Category#product_categories instead.'
      )
      product_categories
    end

    has_many :product_type_categories, class_name: 'Spree::ProductTypeCategory', foreign_key: :category_id, dependent: :destroy
    has_many :product_types, through: :product_type_categories, class_name: 'Spree::ProductType'

    has_many :promotion_rule_categories, class_name: 'Spree::PromotionRuleCategory', dependent: :destroy

    has_many :publications, class_name: 'Spree::CategoryPublication', dependent: :destroy, inverse_of: :category, autosave: true
    include Spree::ChannelPublishable

    publishable_on_channels :publications
    publishes_lifecycle_events
    has_many :promotion_rules, through: :promotion_rule_categories, class_name: 'Spree::PromotionRule'

    #
    # Attachments
    #
    has_one_attached :image, service: Spree.public_storage_service_name
    has_one_attached :square_image, service: Spree.public_storage_service_name
    signed_id_attachments :image, :square_image
    # The slots double as media-library placements, so an upload here is
    # visible and reusable there (Spree::HasLibraryMedia).
    has_library_media :image, :square_image

    #
    # Validations
    #
    validates :name, presence: true
    # The permalink is the category's full path ("men/clothing/shirts"), so it
    # already encodes the hierarchy — it only has to be unique within its store.
    # Names carry no such constraint: two categories may share a name as long as
    # they sit in different branches, which their permalinks reflect.
    validates :permalink, uniqueness: { scope: :store_id, case_sensitive: false }
    validate :parent_belongs_to_same_store
    with_options length: { maximum: 255 }, allow_blank: true do
      validates :meta_keywords
      validates :meta_description
      validates :meta_title
    end
    # Only a file assigned in this write is checked: a stored one passed when
    # it was attached, and reading it back would cost a query per slot on
    # every save — including each category a product write validates.
    validates :image, content_type: Rails.application.config.active_storage.web_image_content_types,
                      if: -> { attachment_changes.key?('image') }
    validates :square_image, content_type: Rails.application.config.active_storage.web_image_content_types,
                             if: -> { attachment_changes.key?('square_image') }

    #
    # Callbacks
    #
    before_validation :set_permalink, if: :name
    before_save :set_pretty_name
    after_save :touch_ancestors
    after_touch :touch_ancestors
    after_commit :regenerate_pretty_name_and_permalink, on: :update, if: :should_regenerate_pretty_name_and_permalink?
    after_move :regenerate_pretty_name_and_permalink
    after_move :regenerate_translations_pretty_name_and_permalink
    # Moving a subtree shifts its products under a new ancestor chain (and away
    # from the old one), so recompute both branches' inclusive products_count.
    # Capture the old parent before the move; recompute both chains after.
    before_move :capture_parent_before_move
    after_move :recalculate_products_count_after_move
    # A move changes the subtree's ancestor set (indexed category_ids) and its
    # per-grouping positions, so refresh the moved subtree's products in search.
    after_move :reindex_products_after_move
    after_move :regenerate_collections_after_move
    # Destroying a category drops its subtree's products from every ancestor's
    # inclusive count. Recompute the ancestors here (while the doomed subtree's
    # rows still exist) excluding that subtree, since the ProductCategory destroy
    # callbacks can't help: product_categories are removed via destroy_async, so
    # they outlive this callback and their category may already be gone.
    before_destroy :recalculate_ancestors_before_destroy, prepend: true

    #
    # Scopes
    #
    scope :for_store, ->(store) { for_stores([store]) }
    scope :for_stores, ->(stores) { where(store_id: Array(stores).map(&:id)) }
    #
    # Search
    #
    def self.search_by_name(query)
      i18n { name.lower.matches("%#{query.downcase}%") }
    end

    scope :with_matching_name, lambda { |name_to_match|
      value = name_to_match.to_s.strip.downcase

      if Spree.use_translations?
        i18n { name.lower.eq(value) }
      else
        where(arel_table[:name].lower.eq(value))
      end
    }

    #
    #  Ransack
    #
    self.whitelisted_ransackable_associations = %w[parent]
    self.whitelisted_ransackable_attributes = %w[name permalink automatic depth children_count
                                                 products_count pretty_name parent_id]
    search_by :name, :pretty_name
    # The legacy position column is never written, so `position` filters and
    # sorts read #sibling_index: the manual siblings ahead of the category.
    ransacker :position, type: :integer do |parent|
      table = parent.table
      siblings = Arel::Table.new(table_name, as: 'position_siblings')
      same_parent = siblings[:parent_id].eq(table[:parent_id]).
                    or(siblings[:parent_id].eq(nil).and(table[:parent_id].eq(nil)))
      Arel::Nodes::Grouping.new(
        siblings.project(Arel.star.count).
          where(siblings[:store_id].eq(table[:store_id]).and(same_parent)).
          where(siblings[:lft].lt(table[:lft])).
          where(siblings[:automatic].not_eq(true)).ast
      )
    end
    # Sorting by `position` orders by the nested set instead of the ransacker
    # above: siblings come out in the same order, and PostgreSQL refuses to
    # ORDER BY a subquery on the DISTINCT lists the APIs build.
    # Ransack uses these scopes only for a sort it does not take as an
    # attribute, so `position` is filterable but not an attribute sort.
    scope :sort_by_position_asc, -> { order(lft: :asc) }
    scope :sort_by_position_desc, -> { order(lft: :desc) }

    def self.ransortable_attributes(auth_object = nil)
      super - %w[position]
    end

    #
    # Translations
    #
    TRANSLATABLE_FIELDS = %i[name pretty_name description permalink].freeze
    RICH_TEXT_TRANSLATABLE_FIELDS = %i[description].freeze
    translates(*TRANSLATABLE_FIELDS, column_fallback: Spree.mobility_column_fallback)

    #
    # Rich text
    #
    has_spree_rich_text :description

    # Categories are manual only in 6.0 — rule-based (automatic) membership lives on
    # Spree::Collection. The automatic/rules_match_policy/sort_order columns and the
    # spree_taxon_rules table are retained for the Phase 4 data migration and dropped
    # in 6.3. Nothing creates an automatic category any more, so the model
    # associations carry no scope; the API controllers still apply it as a
    # boundary guard against rows an install has yet to migrate.
    scope :manual, -> { where.not(automatic: true) }

    # Categories published on the channel whose ancestors are all published
    # there too: hiding a category hides its whole subtree, so a storefront
    # never reaches a child whose parent it cannot show.
    #
    # @param channel [Spree::Channel, nil]
    # @return [ActiveRecord::Relation<Spree::Category>]
    def self.published_on(channel)
      table = quoted_table_name
      hidden_ancestors = unscoped.from("#{table} ancestors").select(1).
                         where("ancestors.store_id = #{table}.store_id AND ancestors.lft < #{table}.lft AND ancestors.rgt > #{table}.rgt").
                         where.not('ancestors.id' => Spree::CategoryPublication.published.where(channel_id: channel&.id).select(:category_id))

      super.where.not(hidden_ancestors.arel.exists)
    end

    # A value that changes when the set of categories a channel shows does,
    # for cache keys: one aggregate rather than the ids themselves.
    #
    # @param channel [Spree::Channel, nil]
    # @return [String]
    def self.published_on_version(channel)
      table = quoted_table_name
      published_on(channel).
        pick(Arel.sql('COUNT(*)'), Arel.sql("COALESCE(SUM(#{table}.id), 0)"), Arel.sql("MAX(#{table}.updated_at)")).
        then { |count, id_sum, updated_at| "#{count}-#{id_sum.to_i}-#{updated_at&.to_i}" }
    end

    # The nearest ancestor with no open publication on the channel. Read
    # once for all channels: the publications of one category ask in turn.
    #
    # @param channel_id [Integer]
    # @return [Integer, nil]
    def hiding_ancestor_id_on(channel_id)
      return if parent_id.nil?

      @ancestor_ids_nearest_first ||= ancestors.reorder(lft: :desc).ids
      @live_ancestor_publications ||= Spree::CategoryPublication.published.where(category_id: @ancestor_ids_nearest_first).
                                      pluck(:channel_id, :category_id).to_set
      @ancestor_ids_nearest_first.find { |ancestor_id| @live_ancestor_publications.exclude?([channel_id, ancestor_id]) }
    end

    def manual?
      !automatic?
    end

    def active_products_with_descendants
      @active_products_with_descendants ||= store.products
                                                 .joins(:product_categories)
                                                 .active
                                                 .where(
                                                   Spree::ProductCategory.table_name => {
                                                     category_id: descendants.ids + [id]
                                                   }
                                                 )
    end

    # Recomputes the stored, descendant-inclusive +products_count+ for the given
    # categories AND all of their ancestors — the nodes whose inclusive count can
    # shift when a product_category changes. Counts unique products classified
    # under each node or its descendants (a product reachable through several
    # nodes is counted once per ancestor). Call after any product_category change.
    #
    # @param category_ids [Array<Integer>] categories whose branch counts changed
    def self.recalculate_products_count(category_ids)
      changed = unscoped.where(id: Array(category_ids).compact.uniq)

      # The affected nodes are each changed category plus its ancestors,
      # collected in one read: an ancestor chain per category is a query per
      # node, which a bulk catalog move pays for every category it touched.
      # A nested set makes an ancestor a node whose `lft`/`rgt` span the
      # child's, so one range query answers for all of them.
      changed = changed.to_a
      return if changed.empty?

      ancestor_conditions = changed.map do |category|
        arel_table[:store_id].eq(category.store_id).
          and(arel_table[:lft].lteq(category.lft)).
          and(arel_table[:rgt].gteq(category.rgt))
      end.reduce(:or)

      affected = unscoped.where(ancestor_conditions).to_a

      # One grouped query for the whole set rather than a count per node:
      # this runs on every catalog move, and a deep tree would otherwise
      # spend a query on each affected ancestor.
      counts = distinct_product_counts_for(affected)

      affected.each do |category|
        count = counts.fetch(category.id, 0)
        category.update_column(:products_count, count) if category.products_count != count
      end
    end

    # Distinct product counts per category, each counting its whole subtree.
    # A nested set stores the subtree as an `lft`/`rgt` range, so the tie
    # between a node and its descendants is a range join rather than a
    # separate descendant query for every node.
    #
    # @param categories [Array<Spree::Category>]
    # @return [Hash{Integer => Integer}] category id => distinct product count
    def self.distinct_product_counts_for(categories)
      return {} if categories.empty?

      nodes = arel_table.alias('counted_nodes')
      descendants = arel_table
      product_categories = Spree::ProductCategory.arel_table

      relation = unscoped.
                 from(nodes).
                 joins(
                   Arel::Nodes::InnerJoin.new(
                     descendants,
                     Arel::Nodes::On.new(
                       descendants[:store_id].eq(nodes[:store_id]).
                         and(descendants[:lft].gteq(nodes[:lft])).
                         and(descendants[:rgt].lteq(nodes[:rgt]))
                     )
                   )
                 ).
                 joins(
                   Arel::Nodes::InnerJoin.new(
                     product_categories,
                     Arel::Nodes::On.new(product_categories[:category_id].eq(descendants[:id]))
                   )
                 ).
                 where(nodes[:id].in(categories.map(&:id))).
                 group(nodes[:id])

      relation.distinct.count(product_categories[:product_id])
    end

    # The breadcrumb trail, with the images a serializer renders alongside
    # each crumb already loaded. `ancestors` comes from the nested set and
    # preloads nothing, so drawing a trail would otherwise cost two
    # attachment lookups per level.
    #
    # @return [ActiveRecord::Relation<Spree::Category>]
    def ancestors
      super.with_attached_image.with_attached_square_image
    end

    def slug
      permalink
    end

    def slug=(value)
      self.permalink = value
    end

    self::Translation.class_eval do
      include Spree::SanitizableRichText

      sanitizes_rich_text :description

      before_save :set_permalink
      before_save :set_pretty_name
      after_save :regenerate_pretty_name_and_permalink, if: :should_regenerate_pretty_name_and_permalink?

      def slug
        permalink
      end

      def slug=(value)
        self.permalink = value
      end

      def set_permalink
        self.permalink = persisted? && !will_save_change_to_permalink? ? unique_permalink(generate_slug) : generate_slug
      end

      def set_pretty_name
        self.pretty_name = generate_pretty_name
      end

      def name_with_fallback
        name.blank? ? translated_model[:name] : name
      end

      def pretty_name_with_fallback
        pretty_name.blank? ? translated_model[:pretty_name] : pretty_name
      end

      # Ordered parent-first, so each child builds its path from its parent's
      # already regenerated permalink and pretty name.
      def regenerate_pretty_name_and_permalink
        category_ids = translated_model.cached_self_and_descendants_ids
        Spree::Category::Translation.where(spree_category_id: category_ids).
          in_order_of(:spree_category_id, category_ids).
          each(&:update_pretty_name_and_permalink)
      end

      def update_pretty_name_and_permalink
        update_columns(pretty_name: generate_pretty_name, permalink: unique_permalink(generate_slug), updated_at: Time.current)
      end

      private

      def generate_slug
        own_segment = parent.blank? && will_save_change_to_permalink? ? permalink : permalink.to_s.split('/').last
        own_segment = own_segment.blank? ? name_with_fallback.to_url : own_segment.to_url

        parent.present? ? [parent_permalink_with_fallback, own_segment].join('/') : own_segment
      end

      # A move can land on a path another category in the store already uses
      # in this locale, so suffix it rather than share a permalink. Compared
      # without case, like the category's own permalink.
      def unique_permalink(candidate)
        taken = Spree::Category::Translation.
                joins(:translated_model).
                where(locale: locale).
                where(Spree::Category.table_name => { store_id: translated_model.store_id }).
                where.not(id: id)
        permalink_taken = ->(option) { taken.where(self.class.arel_table[:permalink].lower.eq(option.downcase)).exists? }
        return candidate unless permalink_taken.call(candidate)

        (2..).lazy.map { |suffix| "#{candidate}-#{suffix}" }.find { |option| !permalink_taken.call(option) }
      end

      def generate_pretty_name
        parent.present? ? generate_pretty_name_including_parent : name_with_fallback
      end

      def generate_pretty_name_including_parent
        [parent_pretty_name_with_fallback, (name.blank? ? name_with_fallback : name)].compact.join(' -> ')
      end

      def parent
        translated_model.parent
      end

      def parent_permalink_with_fallback
        localized_parent = parent.translations.find_by(locale: locale)
        localized_parent.present? ? localized_parent.permalink : parent[:permalink]
      end

      def parent_pretty_name_with_fallback
        localized_parent = parent.translations.find_by(locale: locale)
        localized_parent.present? ? localized_parent.pretty_name : parent[:pretty_name]
      end

      def should_regenerate_pretty_name_and_permalink?
        saved_changes.key?(:name) || saved_changes.key?(:permalink)
      end
    end

    # Return meta_title if set otherwise generates from category name
    def seo_title
      meta_title.blank? ? name : meta_title
    end

    def set_pretty_name
      self.pretty_name = generate_pretty_name
    end

    def generate_pretty_name
      [parent&.pretty_name, name].compact.join(' -> ')
    end

    # The permalink is the full path, so only its last segment belongs to this
    # category and the rest comes from the current parent. A permalink typed for
    # a top-level category is kept whole.
    def generate_slug
      # Mobility's dirty tracking hides the change from will_save_change_to_permalink?
      own_segment = parent.blank? && attribute_changed?(:permalink) ? permalink : permalink.to_s.split('/').last
      own_segment = own_segment.blank? ? name.to_url : own_segment.to_url

      parent.present? ? [parent.permalink, own_segment].join('/') : own_segment
    end

    def set_permalink
      if Spree.use_translations?
        translations.each(&:set_permalink)
      else
        # An existing category whose own permalink is not being edited only has
        # its path rebuilt, which can land on one another category holds.
        self.permalink = persisted? && !attribute_changed?(:permalink) ? unique_permalink(generate_slug) : generate_slug
      end
    end

    def regenerate_pretty_name_and_permalink
      Mobility.with_locale(nil) do
        update_columns(pretty_name: generate_pretty_name, permalink: unique_permalink(generate_slug), updated_at: Time.current)
      end

      children.reload.each(&:regenerate_pretty_name_and_permalink_as_child)
    end

    def regenerate_pretty_name_and_permalink_as_child
      Mobility.with_locale(nil) do
        update_columns(pretty_name: generate_pretty_name, permalink: unique_permalink(generate_slug), updated_at: Time.current)
      end

      children.reload.each(&:regenerate_pretty_name_and_permalink_as_child)
    end

    def cached_self_and_descendants_ids
      @cached_self_and_descendants_ids ||= Rails.cache.fetch("#{cache_key_with_version}/descendant-ids") do
        self_and_descendants.ids
      end
    end

    # awesome_nested_set sorts by :lft and :rgt. This call re-inserts the child
    # node so that its resulting position matches the observable 0-indexed position.
    # ** Note ** no :position column needed - a_n_s doesn't handle the reordering if
    #  you bring your own :order_column.
    #
    #  See #3390 for background.
    def child_index=(idx)
      move_to_child_with_index(parent, idx.to_i) unless new_record?
    end

    # 0-based place among the category's manual siblings, in nested-set
    # order: the index the admin reposition endpoint takes. Siblings the
    # storefront hides still count. On a lazily preloaded list, the first
    # call numbers every category of the list in one query.
    #
    # @return [Integer]
    def sibling_index
      return @sibling_index if defined?(@sibling_index)
      return 0 if new_record?

      categories = (lazy_preload_context&.records&.grep(self.class).presence || [self]).select(&:persisted?)
      indexes = self.class.unscoped.manual.
                where(store_id: categories.map(&:store_id).uniq, parent_id: categories.map(&:parent_id).uniq).
                order(:lft).pluck(:store_id, :parent_id, :id).
                group_by { |store_id, parent_id, _id| [store_id, parent_id] }.
                flat_map { |_siblings, rows| rows.each_with_index.map { |row, index| [row.last, index] } }.to_h
      categories.each { |category| category.preloaded_sibling_index = indexes.fetch(category.id, 0) }
      @sibling_index
    end

    protected

    def preloaded_sibling_index=(index)
      @sibling_index = index
    end

    private

    def should_regenerate_pretty_name_and_permalink?
      saved_changes.key?(:name) || saved_changes.key?(:permalink)
    end

    # A move can land on a path another category in the store already holds,
    # which the unique index rejects, so suffix it instead. Compared without
    # case, like the permalink uniqueness validation.
    def unique_permalink(candidate)
      taken = self.class.unscoped.where(store_id: store_id).where.not(id: id)
      permalink_taken = ->(option) { taken.where(self.class.arel_table[:permalink].lower.eq(option.downcase)).exists? }
      return candidate unless permalink_taken.call(candidate)

      (2..).lazy.map { |suffix| "#{candidate}-#{suffix}" }.find { |option| !permalink_taken.call(option) }
    end

    # A move changes which products a category rule that includes
    # subcategories reaches.
    def regenerate_collections_after_move
      store.collections.automatic.with_rule_types(Spree::CollectionRule.reading(:categories)).find_each(&:regenerate_after_commit)
    end

    # Refresh the moved subtree's products in the search index (their ancestor
    # category_ids + per-grouping positions changed). Guarded so DB-provider stores
    # (no indexing) skip the query entirely; enqueue_search_index self-guards too.
    def reindex_products_after_move
      return unless Spree.search_provider.constantize.indexing_required?

      Spree::Product.joins(:product_categories).
        where(Spree::ProductCategory.table_name => { category_id: self_and_descendants.select(:id) }).
        distinct.
        find_each(&:enqueue_search_index)
    rescue NameError
      nil
    end

    # Touches all ancestors at once rather than recursively, to reduce queries.
    def touch_ancestors
      ancestors.update_all(updated_at: Time.current)
    end

    def capture_parent_before_move
      @parent_id_before_move = parent_id_in_database
    end

    # Recompute the inclusive products_count for the moved node's new ancestor
    # chain and the previous parent's chain too (whose subtree just lost this
    # node's products).
    def recalculate_products_count_after_move
      affected = [id, @parent_id_before_move].compact
      @parent_id_before_move = nil
      self.class.recalculate_products_count(affected)
    end

    # Recomputes each ancestor's inclusive products_count as if this subtree were
    # already gone (its product_categories are destroyed asynchronously, so they're
    # still present here). Excludes self_and_descendants from the count.
    def recalculate_ancestors_before_destroy
      doomed_ids = self_and_descendants.ids
      ancestors.each do |ancestor|
        remaining = Spree::ProductCategory.
                    where(category_id: ancestor.self_and_descendants.where.not(id: doomed_ids).select(:id)).
                    distinct.count(:product_id)
        ancestor.update_column(:products_count, remaining) if ancestor.products_count != remaining
      end
    end

    # A category added under a legacy taxonomy-backed parent inherits its
    # taxonomy, so #ensure_store and the .for_store fallback can still resolve a
    # store for installs that have not yet run the 6.0 upgrade task. Removed in
    # 6.3 with Spree::Taxonomy.
    # A tree belongs to one store.
    def parent_belongs_to_same_store
      return if parent.blank?

      parent_store = parent.store
      return if parent_store.blank? || store.blank? || parent_store.id == store.id

      errors.add(:parent, :must_belong_to_same_store)
    end

    # Every category is store-owned, so a new record always gets a store_id:
    # from its parent, or the current store. This is what lets the rest of the
    # model treat store_id as always present.
    def ensure_store
      return if store_id.present?

      self.store = parent&.store || Spree::Store.current
    end

    # One translation's rebuild already covers every locale of the whole subtree.
    def regenerate_translations_pretty_name_and_permalink
      translations.first&.regenerate_pretty_name_and_permalink
    end
  end
end
