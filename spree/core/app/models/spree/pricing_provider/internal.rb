module Spree
  module PricingProvider
    # Spree's own pricing: price lists and their rules, falling back to the
    # variant's base price. What every store uses until it connects something
    # else.
    #
    # The resolution lives here rather than in a separate Pricing::Resolver —
    # it is this provider's implementation, not a seam of its own, and having
    # two entry points invited callers to reach past the provider contract.
    # {Spree::Pricing::Context} stays where it is: it is the question every
    # provider is asked, not part of any one answer.
    class Internal < Base
      # @param context [Spree::Pricing::Context]
      # @return [Spree::Price, nil]
      def price_for(context)
        Resolution.new(context).resolve
      end

      # @param context [Spree::Pricing::Context]
      # @return [Array<Integer>]
      def break_quantities(context)
        # Each quantity is priced on its own afterwards; loaded rows answer
        # them all.
        context.variant.prices.load
        Resolution.new(context).break_quantities
      end

      # The price-list walk itself. A separate object because it memoizes per
      # context (+applicable_price_lists+), while a provider instance is
      # stateless and reused across calls — keeping that state here means a
      # cached provider can never serve one shopper the lists resolved for
      # another.
      class Resolution
        attr_reader :context

        # Initializes the resolver
        # @param context [Spree::Pricing::Context]
        def initialize(context)
          @context = context
        end

        # Returns the best price for the variant
        # @return [Spree::Price]
        # A price-list match wins; the base price (no price_list_id) backstops.
        def resolve
          find_price_from_lists || find_base_price
        end

        # Every quantity at which one of the buyer's lists changes its price
        # for this variant: a rung, a percentage band, or a rule that switches
        # the whole list on or off. Which of them move the price the buyer
        # pays is for {#resolve} to say.
        #
        # @return [Array<Integer>]
        def break_quantities
          return [] if context.variant.product&.sold_at_face_value?

          price_lists_at_any_quantity.flat_map do |price_list|
            rows = rows_for_list(price_list)
            next [] if rows.empty? && !price_list.automatic_pricing?

            rows.map(&:min_quantity) + price_list.break_quantities
          end.uniq
        end

        private

        # Returns the price from applicable price lists. Catalog-attached
        # lists come first — the catalog is the audience, resolved nearest
        # node first — then the rule-matched lists, then the caller falls
        # back to base.
        # @return [Spree::Price]
        # A product sold at face value (a gift card denomination) is never on
        # a price list: a list price would issue a card worth more than was
        # paid.
        def find_price_from_lists
          return if context.variant.product&.sold_at_face_value?

          catalog_price_list_groups.each do |price_lists|
            price = best_price_among(price_lists)
            return price if price
          end

          applicable_price_lists.each do |price_list|
            price = find_price_for_list(price_list)
            return price if price
          end

          nil
        end

        # The cheapest price one node's lists give, nil when none prices this
        # variant. Catalogs sharing a node rank equally, so taking the first to
        # answer charged a company from whichever sorted first rather than the
        # cheaper (docs/plans/6.0-b2b-companies-and-catalogs.md). Equal amounts
        # keep list order, so the answer is stable.
        #
        # @param price_lists [Array<Spree::PriceList>]
        # @return [Spree::Price, nil]
        def best_price_among(price_lists)
          price_lists.filter_map { |price_list| find_price_for_list(price_list) }.min_by(&:amount)
        end

        # Price lists reached through the buyer's effective catalogs, grouped
        # by the node that assigns them and ordered nearest node first — the
        # company subtree, or failing that the customer's groups, or failing
        # that the channel's default catalog. The same chain visibility uses,
        # and its steps are alternatives: a company buyer is priced by their
        # company's agreement and never also by their customer group's
        # ({Spree::Catalog.groups_for_context}).
        #
        # A catalog-attached list applies because the catalog applies: its
        # audience rules are not consulted, since the assignment already
        # answered that question. Its *contextual* rules still are — a
        # VolumeRule asks about the quantity being bought, which no catalog
        # assignment can express, and that combination is what automatic
        # volume pricing is (docs/plans/6.0-price-list-automatic-pricing.md).
        # Status and dates gate the list as before.
        #
        # @return [Array<Array<Spree::PriceList>>]
        def catalog_price_list_groups
          @catalog_price_list_groups ||= catalog_groups_for_context.filter_map do |catalogs|
            lists = catalogs.filter_map(&:price_list).select do |price_list|
              price_list.currently_active? && price_list.contextual_rules_applicable?(context)
            end
            lists.presence
          end
        end

        # Returns the price lists that are applicable to the context by their
        # own rules. Catalog-owned lists never appear here — the FK filter in
        # {Spree::PriceList.for_context} keeps them out in SQL, since an
        # owned list is audience-scoped by its catalog and a rule-less one
        # would otherwise apply to everyone.
        # @return [Array<Spree::PriceList>]
        def applicable_price_lists
          @applicable_price_lists ||= price_lists_for_context.
                                      select { |list| list.applicable?(context) }
        end

        # The lists this buyer can reach by changing only the quantity.
        # @return [Array<Spree::PriceList>]
        def price_lists_at_any_quantity
          owned = catalog_groups_for_context.flatten.filter_map(&:price_list).select(&:currently_active?)

          owned + price_lists_for_context.select { |list| list.applicable_at_any_quantity?(context) }
        end

        # Catalogs that apply to this buyer, through the one entry point
        # visibility and quantity terms also use — what a buyer is shown, what
        # they pay and how much they must take have to come from the same
        # agreement. Grouped by assigning node, since that is where precedence
        # lives. Reuses the request-scoped set for the current store, so a
        # listing does not re-resolve the same buyer per variant.
        # @return [Array<Array<Spree::Catalog>>]
        def catalog_groups_for_context
          Spree::Catalog.groups_for_buyer(
            store: context.store, customer: context.user,
            company: context.company, channel: context.channel
          )
        end

        # Returns the price lists for the context's store
        # Uses Spree::Current.price_lists if the context matches, otherwise fetches directly
        # @return [ActiveRecord::Relation<Spree::PriceList>]
        def price_lists_for_context
          if context.store == Spree::Current.store && context.currency == Spree::Current.currency
            Spree::Current.price_lists
          else
            Spree::PriceList.for_context(context)
          end
        end

        # Returns the price for a given price list. An explicit row wins; a
        # list carrying a percentage adjustment otherwise derives one from the
        # base price.
        #
        # A variant carrying a break ladder on this list is priced by the
        # ladder alone — its rungs are the negotiated terms, and a percentage
        # meant for everything else must not undercut or overprice a figure
        # someone signed. So a line below the ladder's first rung falls to the
        # next list rather than to this one's percentage
        # (docs/plans/6.0-volume-pricing.md).
        #
        # @param price_list [Spree::PriceList]
        # @return [Spree::Price, nil]
        def find_price_for_list(price_list)
          rows = rows_for_list(price_list)

          explicit = rows.select { |row| row.min_quantity <= line_quantity }.max_by(&:min_quantity)
          return explicit if explicit
          return nil unless price_list.automatic_pricing?
          return nil if rows.any?(&:quantity_break?)

          derived_price_for_list(price_list)
        end

        # This variant's chargeable rows on one list in this currency — the
        # rungs of its ladder, which is a single row for a variant with no
        # breaks (docs/plans/6.0-volume-pricing.md).
        #
        # Read once per list and memoized, so the two questions asked of it —
        # which rung this line reaches, and whether a ladder exists at all —
        # cost one lookup rather than two and cannot answer inconsistently.
        #
        # Zero is a valid override (free for this list); only nil placeholder
        # rows (materialized by PriceList#add_products) are skipped, so a
        # placeholder on an adjustment list falls through to the derived amount
        # rather than blocking it. The skip is per row, so a placeholder at one
        # rung does not hide a real amount at a lower one.
        #
        # @param price_list [Spree::PriceList]
        # @return [Array<Spree::Price>]
        def rows_for_list(price_list)
          @rows_for_list ||= {}
          @rows_for_list[price_list.id] ||=
            if prices.loaded?
              prices.select do |row|
                row.currency == currency && row.price_list_id == price_list.id && !row.amount.nil?
              end
            else
              context.variant.prices.
                with_currency(currency).
                where(price_list_id: price_list.id).
                where.not(amount: nil).to_a
            end
        end

        # The context's currency, upcased like every lookup that compares
        # against it.
        #
        # @return [String, nil]
        def currency
          return @currency if defined?(@currency)

          @currency = context.currency&.upcase
        end

        # The size of the line being priced. A context that carries no
        # quantity is asking what one unit costs — a catalogue listing, an
        # export, a report — so it reads the ladder's bottom rung and behaves
        # exactly as it did before breaks existed.
        #
        # @return [Integer]
        def line_quantity
          quantity = context.quantity.to_i
          quantity.positive? ? quantity : 1
        end

        # The base price times the list's factor for this line's size, rounded
        # to the currency's minor unit. Built unsaved and never written: deriving on read is
        # what keeps an adjustment list from drifting when base prices move
        # (docs/plans/6.0-price-list-automatic-pricing.md).
        #
        # A variant with no base price in this currency yields nothing, so the
        # walk moves on to the next list exactly as it would for a list
        # holding no row.
        #
        # @param price_list [Spree::PriceList]
        # @return [Spree::Price, nil]
        def derived_price_for_list(price_list)
          price_list.derived_price_from(base_price, line_quantity)
        end

        # Returns the base price for the variant in the current currency
        # @return [Spree::Price]
        def find_base_price
          base_price || build_empty_price
        end

        # The variant's own price in this currency, or nil when it has none.
        # Memoized: an adjustment list asks for it, and the base fallback may
        # ask again for the same context.
        # @return [Spree::Price, nil]
        def base_price
          return @base_price if defined?(@base_price)

          @base_price = if prices.loaded?
                          prices.detect do |p|
                            p.currency == currency &&
                              p.price_list_id.nil? &&
                              p.amount.present?
                          end
                        else
                          context.variant.prices
                                 .with_currency(currency)
                                 .where(price_list_id: nil)
                                 .where.not(amount: nil)
                                 .first
                        end
        end

        # Returns the prices for the variant
        # @return [ActiveRecord::Relation<Spree::Price>]
        def prices
          context.variant.prices
        end

        # Returns an empty price placeholder for the variant.
        # Uses Price.new instead of prices.build to avoid polluting the association
        # with an unsaved record that would fail validation on variant save.
        # @return [Spree::Price]
        def build_empty_price
          Spree::Price.new(
            variant_id: context.variant.id,
            # Upcased like every lookup above, so the placeholder's currency
            # cannot differ in casing from the prices it stood in for.
            currency: context.currency&.upcase,
            amount: nil,
            price_list_id: nil
          )
        end
      end
    end
  end
end
