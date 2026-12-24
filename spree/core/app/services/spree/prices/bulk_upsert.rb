module Spree
  module Prices
    # Bulk-writes Spree::Price rows and sweeps stale placeholder rows in
    # one transaction.
    #
    # `spree_prices` is guarded by two partial unique indexes on PG/SQLite
    # (collapsed to one composite index on MySQL):
    #   - base prices (price_list_id IS NULL): unique on (variant_id, currency)
    #   - overrides   (price_list_id IS NOT NULL): unique on
    #     (variant_id, currency, price_list_id, min_quantity)
    # A single `upsert_all` can only target one index, so rows ship in two
    # batches — base vs override — each routed to the correct ON CONFLICT.
    #
    # Both indexes are also partial on `amount IS NOT NULL`, so `upsert_all`
    # can't see placeholder rows (amount IS NULL) as conflict targets —
    # filling in a placeholder via upsert inserts a sibling row instead of
    # updating. The post-write sweep removes those.
    class BulkUpsert
      prepend Spree::ServiceModule::Base

      # Two partial unique indexes guard `spree_prices` on PG/SQLite:
      #   - base prices (price_list_id IS NULL): unique on (variant_id, currency)
      #   - overrides   (price_list_id IS NOT NULL): unique on
      #     (variant_id, currency, price_list_id, min_quantity)
      # A single `upsert_all` can only target one index, so base-price rows
      # and override rows ship in separate batches.
      BASE_UNIQUE_BY = %i[variant_id currency].freeze
      OVERRIDE_UNIQUE_BY = %i[variant_id currency price_list_id min_quantity].freeze

      # @param rows [Array<Hash>] each row must carry
      #   `variant_id`, `currency`, and `amount`; `price_list_id`,
      #   `min_quantity` and `compare_at_amount` are optional. A blank
      #   `amount` is treated as "clear this price", and a blank
      #   `min_quantity` means the ladder's bottom rung.
      # @return [Spree::ServiceModule::Result] success carries
      #   `{ price_count: N }` — the number of rows passed to `upsert_all`.
      #   Fails with the offending rows when a batch carries an unusable
      #   `min_quantity`, puts a quantity on a base price, names one rung twice,
      #   would take a variant past
      #   {Spree::Price::MAXIMUM_BREAKS_PER_VARIANT} breaks on one list, or
      #   would leave a ladder charging more for a bigger order. This path
      #   writes in SQL and runs no model validations, so the checks live here
      #   rather than in each of the three writers that reach it
      #   (docs/plans/6.0-volume-pricing.md).
      def call(rows:)
        rows = Array(rows).map { |r| r.with_indifferent_access }
        keyed = rows.select { |r| r[:variant_id].present? && r[:currency].present? }
        unreadable = rows_with_malformed_amount(keyed)
        return failure(nil, malformed_amounts: unreadable) if unreadable.any?

        # Amounts are parsed once, here; everything below reads numbers.
        keyed = keyed.map { |r| r.merge(amount: Spree::Money::Rounding.parse_decimal(r[:amount]), compare_at_amount: Spree::Money::Rounding.parse_decimal(r[:compare_at_amount])) }
        # Checked before anything is deduped: `row_key` coerces the quantity,
        # so two malformed rows would collapse into one and the batch would be
        # judged on a shape the caller never sent.
        malformed = rows_with_unusable_quantity(keyed)
        return failure(nil, invalid_quantities: malformed) if malformed.any?

        negative = rows_with_negative_amount(keyed)
        return failure(nil, invalid_amounts: negative) if negative.any?

        # A base price is one row per (variant, currency) whatever quantity it
        # names, so a quantity here would upsert onto a key it does not
        # describe. The model refuses it in `break_requires_price_list`, which
        # this SQL path never runs.
        misplaced = base_rows_with_quantity(keyed)
        return failure(nil, quantities_on_base_prices: misplaced) if misplaced.any?

        duplicates = rows_with_duplicate_quantity(keyed)
        return failure(nil, duplicate_quantities: duplicates) if duplicates.any?

        upsert_rows, clear_rows = keyed.partition { |r| r[:amount].present? }
        # A clear at a quantity the batch also prices is a rung moving onto
        # it, so the amount wins.
        claimed = upsert_rows.map { |r| row_key(r) }.to_set
        clear_rows = clear_rows.reject { |r| claimed.include?(row_key(r)) }

        payload = build_payload(upsert_rows)
        affected_keys = (upsert_rows + clear_rows).map { |r| row_key(r) }

        return success(price_count: 0) if affected_keys.empty?

        stored = stored_rungs(upsert_rows + clear_rows)

        over_cap = ladders_over_cap(upsert_rows, clear_rows, stored)
        return failure(nil, over_cap: over_cap) if over_cap.any?

        rising = rising_ladders(upsert_rows, clear_rows, stored)
        return failure(nil, rising_ladders: rising) if rising.any?

        base_rows, override_rows = payload.partition { |r| r[:price_list_id].nil? }

        write_and_announce(base_rows, override_rows, upsert_rows, clear_rows, affected_keys, stored)

        success(price_count: payload.length)
      end

      private

      def write_and_announce(base_rows, override_rows, upsert_rows, clear_rows, affected_keys, stored)
        base_keys = announced_base_keys(affected_keys)
        # Read before the transaction, which on MySQL must open with its locks.
        base_price_ids = base_prices(base_keys).values.map(&:id)

        Spree::Price.transaction do
          products_before = current_products(affected_keys)
          list_rows = (upsert_rows + clear_rows).select { |row| row[:price_list_id].present? }
          stored = stored_rungs(upsert_rows + clear_rows) if list_rows.any? && Spree::Events.enabled?
          base_before = lock_base_prices(base_keys, base_price_ids)
          write_rows(base_rows, override_rows, upsert_rows, clear_rows, affected_keys)
          register_new_products(products_before)
          announce_price_changes(list_rows, stored)
          announce_base_price_changes(base_keys, base_before)
        end
      end

      # The SQL writes skip the callbacks that publish `price.*`, so a base
      # price publishes them here. The amounts it had go in the metadata: the
      # payload is the price as it is now, and no changeset is left to ask.
      def announce_base_price_changes(keys, before)
        after = base_prices(keys)
        events = keys.filter_map { |key| base_price_event(before[key], after[key]) }
        return if events.empty?

        # Each event is published in the store of its price's product.
        ActiveRecord::Associations::Preloader.new(records: events.map(&:first), associations: { variant: { product: :store } }).call

        ActiveRecord.after_all_transactions_commit do
          events.each { |price, *event| price.publish_event(*event) }
        end
      end

      # @return [Array, nil] the price, then the arguments of its `publish_event`
      def base_price_event(before, after)
        return if before.nil? && after.nil?
        return [after, 'price.created'] if before.nil?

        previous = { previous_amount: before.amount, previous_compare_at_amount: before.compare_at_amount }
        metadata = previous.transform_values do |amount|
          Spree::Money::Rounding.format(amount, before.currency, unit_price: true) if amount
        end
        return [before, 'price.deleted', nil, metadata] if after.nil?
        return if previous.values == [after.amount, after.compare_at_amount]

        [after, 'price.updated', nil, metadata]
      end

      # The base prices this batch writes, as `[variant_id, currency]` pairs, or
      # none when their lifecycle events are off.
      def announced_base_keys(affected_keys)
        return [] unless Spree::Price.publish_events && Spree::Events.lifecycle_enabled?

        affected_keys.select { |key| key[2].nil? }.map { |key| key.first(2) }.uniq
      end

      # Locks the prices about to be replaced, so the amounts announced as
      # previous are the ones this write replaces. Locked by id, since a MySQL
      # lock on a missing row blocks its neighbours.
      #
      # A key with no price is read again, in case another writer has just added
      # one. Nothing is locked for it: locking the variant before its price is
      # the reverse of every other writer's order, and would deadlock with them.
      #
      # @return [Hash] as {#base_prices}
      def lock_base_prices(keys, price_ids)
        locked = base_prices(keys, Spree::Price.where(id: price_ids).lock)

        # A request's query cache would answer with the earlier read.
        Spree::Price.uncached { locked.merge(base_prices(keys - locked.keys)) }
      end

      # Base prices charging an amount. MySQL can hold two for one key; the
      # oldest is the one the write changes, so it is the one returned.
      #
      # @param keys [Array<Array>] `[variant_id, currency]` pairs
      # @return [Hash] `{ [variant_id, currency] => Spree::Price }`
      def base_prices(keys, scope = Spree::Price.all)
        return {} if keys.empty?

        scope.listing.
          where(variant_id: keys.map(&:first).uniq, currency: keys.map(&:last).uniq).
          order(:id).
          reverse.
          index_by { |price| [price.variant_id.to_s, price.currency] }.
          slice(*keys)
      end

      def announce_price_changes(rows, stored)
        return unless Spree::Events.enabled?
        return if rows.empty?

        rows_by_list = rows.group_by { |row| row[:price_list_id].to_s }
        products = variant_products(rows)

        Spree::PriceList.where(id: rows_by_list.keys).find_each do |price_list|
          changes = rows_by_list.fetch(price_list.id.to_s, []).filter_map do |row|
            change_for(row, stored, products)
          end

          price_list.publish_price_events(changes)
        end
      end

      def change_for(row, stored, products)
        quantity = quantity_of(row)
        previous = stored.dig(ladder_key(row), quantity)
        return nil if previous == row[:amount]

        {
          variant_id: row[:variant_id].to_s,
          product_id: products[row[:variant_id].to_s],
          currency: row[:currency],
          min_quantity: quantity,
          amount: row[:amount],
          previous_amount: previous
        }
      end

      # @return [Hash{String => Integer}] variant id => product id
      def variant_products(rows)
        Spree::Variant.where(id: rows.pluck(:variant_id).uniq).
          pluck(:id, :product_id).
          to_h { |variant_id, product_id| [variant_id.to_s, product_id] }
      end

      def write_rows(base_rows, override_rows, upsert_rows, clear_rows, affected_keys)
        # MySQL treats NULL values as distinct in unique indexes, so
        # `ON DUPLICATE KEY UPDATE` never fires for base prices —
        # `upsert_all` would silently insert a sibling row. Route base
        # rows through a SELECT-then-UPDATE/INSERT path on MySQL only.
        if base_rows.any? && mysql?
          upsert_base_rows_for_mysql(base_rows)
        else
          upsert_batch(base_rows, BASE_UNIQUE_BY)
        end
        upsert_batch(override_rows, OVERRIDE_UNIQUE_BY)
        cleared_variant_ids = sweep(affected_keys, clear_rows)
        # `upsert_all` and `delete_all` both skip AR callbacks, so the
        # `Price -> Variant -> Product` `touch:` chain never fires —
        # downstream caches (`cache_key_with_version`) would stay stale.
        # A blank row clearing a rung that had no amount changes nothing,
        # so only priced rows and cleared amounts touch their variant.
        touch_variants((upsert_rows.map { |r| r[:variant_id].to_s } + cleared_variant_ids).uniq)
      end

      def current_products(affected_keys)
        keys_by_list = affected_keys.reject { |key| key[2].nil? }.group_by { |key| key[2] }
        return [] if keys_by_list.empty?

        # Must be first read in the transaction: MySQL fixes its repeatable-read
        # snapshot at the first consistent read, and one taken before the lock
        # would hide what the writer we queued behind committed.
        price_lists = Spree::PriceList.lock.where(id: keys_by_list.keys).order(:id).to_a

        products = Spree::Variant.where(id: affected_keys.pluck(0).uniq).pluck(:id, :product_id).
                   to_h { |variant_id, product_id| [variant_id.to_s, product_id] }

        price_lists.map do |price_list|
          product_ids = keys_by_list.fetch(price_list.id.to_s, []).
                        filter_map { |key| products[key[0]] }.uniq
          [price_list, product_ids, price_list.products.where(id: product_ids).ids]
        end
      end

      def register_new_products(products_before)
        products_before.each do |price_list, product_ids, previously_priced_ids|
          price_list.register_new_products(product_ids, previously_priced_ids)
          price_list.register_departed_products(previously_priced_ids)
        end
      end

      # `update_only` lists only domain columns. Rails adds `updated_at`
      # automatically (when `record_timestamps` is on, which it is for
      # `Spree::Price`); listing it explicitly here produces
      # `SET updated_at = …, updated_at = …` on PG and the statement fails
      # with "multiple assignments to same column".
      def upsert_batch(rows, unique_by)
        return if rows.empty?

        Spree::Price.upsert_all(
          rows,
          update_only: %i[amount compare_at_amount],
          **upsert_opts(unique_by)
        )
      end

      def build_payload(rows)
        now = Time.current
        rows.map do |row|
          {
            variant_id: row[:variant_id],
            currency: row[:currency],
            price_list_id: row[:price_list_id],
            min_quantity: quantity_of(row),
            amount: row[:amount],
            compare_at_amount: row[:compare_at_amount],
            created_at: now,
            updated_at: now
          }
        end
      end

      # A row identifies one rung of one ladder. Rows arriving without a
      # quantity address the bottom rung, which is every row written before
      # breaks existed (docs/plans/6.0-volume-pricing.md).
      def row_key(row)
        [row[:variant_id].to_s, row[:currency], row[:price_list_id].presence&.to_s, quantity_of(row)]
      end

      # Absent means the ladder's bottom rung. Anything present must be a
      # positive whole number — see #rows_with_unusable_quantity, which
      # refuses the batch before this coerces anything.
      def quantity_of(row)
        return 1 if row[:min_quantity].blank?

        parse_quantity(row[:min_quantity])
      end

      # Base ten, strictly: `to_i` would read "0x10" as 0 and `Integer()`
      # would read "010" as octal, and the two disagreeing is how a rung lands
      # at a quantity nobody typed. Nil for anything that is not a whole number.
      def parse_quantity(raw)
        return raw if raw.is_a?(Integer)

        Integer(raw.to_s.strip, 10, exception: false)
      end

      # Rows whose amount is not a number or plain decimal text ("1,599.99",
      # `false`), refused before a malformed value can read as "clear".
      def rows_with_malformed_amount(rows)
        rows.each_with_index.filter_map do |row, index|
          Spree::Money::Rounding.parse_decimal(row[:amount])
          Spree::Money::Rounding.parse_decimal(row[:compare_at_amount])
          nil
        rescue Spree::Money::InvalidFormat
          { index: index }
        end
      end

      # Rows pricing below zero. This path runs no model validations, so the
      # sign is checked here for every caller rather than in each of them.
      def rows_with_negative_amount(rows)
        rows.each_with_index.filter_map do |row, index|
          { index: index } if row[:amount]&.negative? || row[:compare_at_amount]&.negative?
        end
      end

      # Rows whose `min_quantity` is present but not a positive whole number.
      #
      # Coercing these with `to_i` would turn a typo into quantity 1 and
      # overwrite the contracted price the variant is actually sold at — the
      # row a customer is charged (docs/plans/6.0-volume-pricing.md). This
      # path writes in SQL and runs no model validations, so the check has to
      # happen here.
      #
      # @param rows [Array<Hash>]
      # @return [Array<Hash>] `[{ index: }, ...]` for the offending rows
      def rows_with_unusable_quantity(rows)
        rows.each_with_index.filter_map do |row, index|
          raw = row[:min_quantity]
          next if raw.blank?

          quantity = parse_quantity(raw)
          { index: index } if quantity.nil? || quantity < 1
        end
      end

      # Which ladders this batch would take past the cap, counted the way the
      # constant is named: breaks *above* the bottom rung, so a variant priced
      # at one figure plus ten breaks is exactly at the limit.
      #
      # @param rows [Array<Hash>] the rows carrying an amount
      # @param cleared_rows [Array<Hash>] the rows whose blank amount removes a rung
      # @param stored [Hash] `{ ladder_key => { quantity => amount } }` as stored
      # @return [Array<Hash>] `[{ variant_id:, currency:, price_list_id: }, ...]`
      def ladders_over_cap(rows, cleared_rows, stored)
        touched = breaks_by_ladder(rows)
        return [] if touched.empty?

        cleared = breaks_by_ladder(cleared_rows)

        touched.filter_map do |key, incoming|
          # Stored rungs this batch does not name are the ones that survive it;
          # counting the rest as well would refuse a merchant who deleted two
          # rungs and added two others, whose ladder ends the size it began.
          survivors = stored.fetch(key, {}).keys.reject { |quantity| quantity == 1 }.to_set - cleared.fetch(key, Set.new)
          next if (survivors | incoming).size <= Spree::Price::MAXIMUM_BREAKS_PER_VARIANT

          { variant_id: key[0], currency: key[1], price_list_id: key[2] }
        end
      end

      # The break quantities each ladder in these rows carries.
      def breaks_by_ladder(rows)
        rows.
          reject { |row| row[:price_list_id].blank? || quantity_of(row) == 1 }.
          group_by { |row| ladder_key(row) }.
          transform_values { |group| group.map { |row| quantity_of(row) }.to_set }
      end

      # Base-price rows naming a quantity. A base price is one row per
      # (variant, currency), so the quantity describes nothing and the row
      # would upsert onto a key it does not match.
      #
      # @return [Array<Hash>] `[{ index: }, ...]`
      def base_rows_with_quantity(rows)
        rows.each_with_index.filter_map do |row, index|
          { index: index } if row[:price_list_id].blank? && quantity_of(row) != 1
        end
      end

      # Rows repeating a rung the batch has already priced. Only amounts
      # collide: a clear at the same key is a rung moving onto it, which #call
      # resolves in favour of the amount.
      #
      # @param rows [Array<Hash>]
      # @return [Array<Hash>] `[{ index:, min_quantity: }, ...]`
      def rows_with_duplicate_quantity(rows)
        seen = Set.new

        rows.each_with_index.filter_map do |row, index|
          next if row[:amount].blank?

          { index: index, min_quantity: quantity_of(row) } unless seen.add?(row_key(row))
        end
      end

      # Ladders this batch would leave charging more for a bigger order. A rung
      # must not cost more than the rung beneath it, or than the base price for
      # a ladder starting above one unit; a bottom rung above base is a dearer
      # agreement, which is allowed. Judged on the state the batch leaves, not
      # on what it changed: no write path can produce a rising ladder, so one
      # found rising came from outside them and must be repaired rather than
      # built on. Base is the floor even where another list would undercut it
      # below the threshold — the write path cannot know which list wins for
      # which buyer (docs/plans/6.0-volume-pricing.md).
      #
      # @param rows [Array<Hash>] the rows carrying an amount
      # @param cleared_rows [Array<Hash>] the rows whose blank amount removes a rung
      # @param stored [Hash] `{ ladder_key => { quantity => amount } }` as stored
      # @return [Array<Hash>] the offending rung and the price it must not exceed
      def rising_ladders(rows, cleared_rows, stored)
        keys = ladder_keys_to_check(rows + cleared_rows, stored)
        return [] if keys.empty?

        incoming = rungs_by_ladder(rows)
        cleared = breaks_and_bottom_by_ladder(cleared_rows)
        floors = base_floors(rows, cleared_rows, keys)

        keys.filter_map do |key|
          dropped = cleared.fetch(key, Set.new)
          now = stored.fetch(key, {}).reject { |quantity, _| dropped.include?(quantity) }.
                merge(incoming.fetch(key, {}))

          breach = Spree::Price.rising_rung(now.sort_by(&:first), floors[key.first(2)])
          next if breach.nil?

          { variant_id: key[0], currency: key[1], price_list_id: key[2],
            min_quantity: breach[0], amount: breach[1], floor: breach[2] }
        end
      end

      # The ladders whose shape or floor this batch could change: those it
      # writes rows on, plus every stored ladder of a variant whose base price
      # it moves — lowering the shop price under a break raises the bill at the
      # threshold just as surely as mispricing the break.
      def ladder_keys_to_check(rows, stored)
        own = rows.reject { |row| row[:price_list_id].blank? }.map { |row| ladder_key(row) }
        rebased = rows.select { |row| row[:price_list_id].blank? }.
                  map { |row| [row[:variant_id].to_s, row[:currency]] }.to_set
        return own.uniq if rebased.empty?

        (own + stored.keys.select { |key| rebased.include?(key.first(2)) }).uniq
      end

      # `{ ladder_key => { quantity => amount } }` for these rows.
      def rungs_by_ladder(rows)
        rows.
          reject { |row| row[:price_list_id].blank? }.
          group_by { |row| ladder_key(row) }.
          transform_values { |group| group.to_h { |row| [quantity_of(row), row[:amount]] } }
      end

      # Every quantity these rows remove, bottom rung included — unlike the cap
      # check, which only counts breaks.
      def breaks_and_bottom_by_ladder(rows)
        rows.
          reject { |row| row[:price_list_id].blank? }.
          group_by { |row| ladder_key(row) }.
          transform_values { |group| group.map { |row| quantity_of(row) }.to_set }
      end

      # The stored rungs of every ladder this batch touches, and of every
      # ladder whose base price it moves. Placeholder rows charge nothing, so a
      # ladder whose quantity-1 row is a placeholder starts at its first real
      # break. Cross-pairs the `IN` clauses pull in are dropped by the lookup,
      # as in #sweep.
      #
      # @param rows [Array<Hash>]
      # @return [Hash] `{ ladder_key => { quantity => amount } }`
      def stored_rungs(rows)
        variant_ids = rows.map { |row| row[:variant_id] }.uniq
        currencies = rows.map { |row| row[:currency] }.uniq
        return {} if variant_ids.empty?

        Spree::Price.
          where(variant_id: variant_ids, currency: currencies).
          where.not(price_list_id: nil).
          where.not(amount: nil).
          pluck(:variant_id, :currency, :price_list_id, :min_quantity, :amount).
          group_by { |variant_id, currency, price_list_id, _, _| [variant_id.to_s, currency, price_list_id.to_s] }.
          transform_values { |rungs| rungs.to_h { |rung| [rung[3], rung[4]] } }
      end

      # The base price each ladder falls through to, as this batch would leave
      # it, so a save that moves both the shop price and a break is judged on
      # the pair it sent.
      #
      # @return [Hash] `{ [variant_id, currency] => amount }`
      def base_floors(rows, cleared_rows, keys)
        pairs = keys.map { |key| key.first(2) }.uniq
        return {} if pairs.empty?

        stored = Spree::Price.
                 where(variant_id: pairs.map(&:first), currency: pairs.map(&:last), price_list_id: nil).
                 where.not(amount: nil).
                 pluck(:variant_id, :currency, :amount).
                 to_h { |variant_id, currency, amount| [[variant_id.to_s, currency], amount] }

        written = rows.select { |row| row[:price_list_id].blank? }.
                  to_h { |row| [[row[:variant_id].to_s, row[:currency]], row[:amount]] }
        removed = cleared_rows.select { |row| row[:price_list_id].blank? }.
                  map { |row| [row[:variant_id].to_s, row[:currency]] }

        stored.merge(written).except(*removed)
      end

      # A ladder is one variant's rungs, in one currency, on one list.
      def ladder_key(row)
        [row[:variant_id].to_s, row[:currency], row[:price_list_id].to_s]
      end

      def sweep(affected_keys, clear_rows)
        cleared_keys = clear_rows.map { |r| row_key(r) }.to_set
        affected_set = affected_keys.to_set

        candidates = Spree::Price
          .where(
            variant_id: affected_keys.map { |k| k[0] }.uniq,
            currency: affected_keys.map { |k| k[1] }.uniq,
            price_list_id: affected_keys.map { |k| k[2] }.uniq,
            min_quantity: affected_keys.map { |k| k[3] }.uniq
          )
          .pluck(:id, :variant_id, :currency, :price_list_id, :min_quantity, :amount)

        doomed = candidates.select do |_, variant_id, currency, price_list_id, min_quantity, amount|
          key = [variant_id.to_s, currency, price_list_id&.to_s, min_quantity]
          affected_set.include?(key) && (amount.nil? || cleared_keys.include?(key))
        end

        Spree::Price.where(id: doomed.map(&:first)).delete_all if doomed.any?

        doomed.filter_map { |_, variant_id, *, amount| variant_id.to_s if amount }
      end

      # Bumps `updated_at` on the affected variants and their parent
      # products to invalidate `cache_key_with_version`-based caches —
      # `upsert_all` and `delete_all` skip the `Price -> Variant` and
      # `Variant -> Product` `touch:` chains otherwise.
      #
      # We use `touch_all` rather than per-record `Variant#touch`: it bumps
      # every affected row in a single UPDATE. It also skips the product's
      # commit callbacks, so the search index, which stores prices, is
      # refreshed here, collections with price or sale rules re-match the
      # products, and the store's product feeds are regenerated.
      def touch_variants(variant_ids)
        return if variant_ids.empty?

        variants = Spree::Variant.where(id: variant_ids)
        products = Spree::Product.where(id: variants.select(:product_id))
        variants.touch_all
        products.touch_all
        products.includes(:store).group_by(&:store).each do |store, store_products|
          store_products.each(&:enqueue_search_index)
          next unless store

          Spree::Product.bulk_auto_match_collections(store, store_products.map(&:id), changed: [:prices])
          ActiveRecord.after_all_transactions_commit { Spree::DataFeed.mark_stale(store) }
        end
      end

      # MySQL infers conflict targets from its own unique indexes and
      # rejects an explicit `unique_by`.
      def upsert_opts(unique_by)
        return {} if mysql?

        { unique_by: unique_by }
      end

      def mysql?
        Spree.mysql?
      end

      # MySQL-only path: NULLs are distinct in unique indexes, so
      # `(variant_id, currency, NULL)` doesn't conflict with another
      # `(variant_id, currency, NULL)` — `upsert_all` would insert a
      # sibling instead of updating. Look up existing base rows first,
      # update them one by one, and `insert_all` the rest.
      def upsert_base_rows_for_mysql(rows)
        rows_by_key = rows.index_by { |r| [r[:variant_id], r[:currency]] }

        # Prices charging an amount come first: filling in a placeholder
        # beside one would leave the variant with two prices.
        Spree::Price.where(
          variant_id: rows.map { |r| r[:variant_id] }.uniq,
          currency: rows.map { |r| r[:currency] }.uniq,
          price_list_id: nil
        ).sort_by { |price| [price.amount.nil? ? 1 : 0, price.id] }.each do |price|
          # The `IN (...)` query can return cross-pairs (e.g. `v=1,c=EUR`
          # exists in the DB even though the caller only passed `v=1,c=USD`
          # and `v=2,c=EUR`). Skip rows the caller didn't request.
          row = rows_by_key.delete([price.variant_id, price.currency])
          next unless row

          price.update_columns(
            amount: row[:amount],
            compare_at_amount: row[:compare_at_amount],
            updated_at: row[:updated_at]
          )
        end

        Spree::Price.insert_all(rows_by_key.values) if rows_by_key.any?
      end
    end
  end
end
