# frozen_string_literal: true

# 5.6 → 6.0: finish promoting shipping categories into delivery profiles
# (docs/plans/6.0-delivery-profiles.md). The schema migration renamed the
# table and the product foreign key, so 5.x rows arrive as store-less,
# kind-less profiles; this task makes the judgement calls the migration
# deliberately left out: store assignment, kind detection, folding
# non-narrowing categories into the store default, and re-homing methods
# from the legacy method↔category m:n (spree_shipping_method_categories,
# which survives to 6.3 as this task's source and rollback reference).
namespace :spree do
  desc 'Assign 5.x shipping-category rows their store, kind and methods as delivery profiles'
  task migrate_delivery_profiles: :environment do
    # The m:n has no model anymore — read it anonymously.
    method_categories = Class.new(ActiveRecord::Base) { self.table_name = 'spree_shipping_method_categories' }
    has_legacy_join = method_categories.table_exists?

    digital_provider = 'Spree::FulfillmentProvider::Digital'

    # 5.x methods have no store until backfill_delivery_and_stock_store_ids
    # runs (later in the upgrade). Resolve them to the default store, exactly
    # as that backfill will.
    default_store_id = Spree::Store.default&.id
    methods_of_store = lambda do |store_id|
      Spree::DeliveryMethod.unscoped.where(store_id: store_id == default_store_id ? [store_id, nil] : store_id)
    end
    # A kept 5.x category may already hold a name, in any case.
    available_profile_name = lambda do |store_id, name|
      taken = ->(candidate) { Spree::DeliveryProfile.where(store_id: store_id).exists?(['LOWER(name) = ?', candidate.downcase]) }
      candidate = name
      suffix = 1
      candidate = "#{name} #{suffix += 1}" while taken.call(candidate)
      candidate
    end

    # A store an earlier release upgraded converted its zones, all into the
    # default profile, while no method had a profile. Each method moved here
    # takes its zone along in the same transaction, so checkout never sees it
    # in its profile without its destinations, and a rerun never finds it so.
    zones_converted = Spree::DeliveryZonesMigration.conversion_done?
    zones_copied = 0
    zoneless = []
    settle_zones = lambda do |method_ids|
      next unless zones_converted

      methods = Spree::DeliveryMethod.unscoped.where(id: method_ids)
      zones_copied += Spree::DeliveryZonesMigration.move_zones_to_method_profiles(methods)
      zoneless.concat(Spree::DeliveryZonesMigration.give_empty_zones(methods, default_store_id))
    end

    # One transaction per category, so a rerun never finds a promoted profile
    # whose methods were not moved in yet.
    Spree::DeliveryProfile.where(store_id: nil).find_each do |legacy_profile|
      Spree::DeliveryProfile.transaction do
        linked_method_ids = if has_legacy_join
                              method_categories.where(shipping_category_id: legacy_profile.id).
                                pluck(:shipping_method_id)
                            else
                              []
                            end

        store_ids = Spree::Product.unscoped.where(delivery_profile_id: legacy_profile.id).
                    distinct.pluck(:store_id).compact
        # A category no product uses still keeps its methods off every other
        # product, so it stays a profile in its methods' stores, never folded.
        used = store_ids.any?
        unless used
          store_ids = Spree::DeliveryMethod.unscoped.where(id: linked_method_ids, deleted_at: nil).
                      distinct.pluck(:store_id).map { |store_id| store_id || default_store_id }.compact.uniq
        end

        if store_ids.empty?
          puts "profile #{legacy_profile.id} (#{legacy_profile.name}): no products or methods reference it — removed"
          legacy_profile.delete
          next
        end

        # Categories were global; products are single-store. The first store
        # keeps the row, every further store gets its own copy.
        store_ids.each_with_index do |store_id, index|
          store = Spree::Store.find(store_id)
          default_profile = store.default_delivery_profile

          category_methods = methods_of_store.call(store_id).where(id: linked_method_ids)
          store_methods = methods_of_store.call(store_id)

          # Deleted methods served no product, so they decide neither the kind
          # nor whether a category narrows.
          live_category_methods = category_methods.where(deleted_at: nil)
          digital = live_category_methods.any? && live_category_methods.where.not(fulfillment_provider: digital_provider).none?
          # A category narrows when its method set differs from the store's
          # full set — only then does it carry information worth keeping. One
          # with no live methods offered its products nothing, so it narrows too.
          narrowing = live_category_methods.none? || live_category_methods.count != store_methods.where(deleted_at: nil).count

          if used && !digital && !narrowing
            count = Spree::Product.unscoped.where(delivery_profile_id: legacy_profile.id, store_id: store_id).
                    update_all(delivery_profile_id: default_profile.id)
            puts "store #{store.code}: category '#{legacy_profile.name}' does not narrow the method set — " \
                 "#{count} products moved to the default profile"
            next
          end

          target = if index.zero?
                     legacy_profile
                   else
                     Spree::DeliveryProfile.new(name: legacy_profile.name)
                   end
          target.store_id = store_id
          target.type = digital ? 'Spree::DeliveryProfiles::Digital' : 'Spree::DeliveryProfiles::Shipping'
          if Spree::DeliveryProfile.where(store_id: store_id).where.not(id: target.id).exists?(['LOWER(name) = ?', target.name.downcase])
            target.name = available_profile_name.call(store_id, "#{legacy_profile.name} (#{store.code})")
          end
          target.save!(validate: false)
          # Promoted rows are updates, so the after_create hook never made
          # their default origin group.
          origin_group = target.delivery_origin_groups.first || target.delivery_origin_groups.create!

          unless index.zero?
            Spree::Product.unscoped.where(delivery_profile_id: legacy_profile.id, store_id: store_id).
              update_all(delivery_profile_id: target.id)
          end

          # A method solely linked to this category moves in with it; a method
          # shared across categories cannot be expressed single-parent. One the
          # profile's kind refuses is left to the fallback below, which routes it
          # by provider.
          refused = []
          moved_ids = []
          category_methods.find_each do |method|
            other_links = method_categories.where(shipping_method_id: method.id).
                          where.not(shipping_category_id: legacy_profile.id).count
            if (method.fulfillment_provider == digital_provider) != digital
              refused << method if other_links.zero? && method.deleted_at.nil?
              next
            end

            if other_links.zero?
              method.update_columns(store_id: store_id, delivery_profile_id: target.id, delivery_origin_group_id: origin_group.id)
              moved_ids << method.id
            else
              puts "WARNING store #{store.code}: delivery method #{method.id} (#{method.name}) was linked to " \
                   "#{other_links + 1} categories — it stays in the default profile and no longer serves " \
                   "'#{target.name}'. Recreate it inside that profile if intended."
            end
          end

          # The fallback's profiles serve other products, which these methods
          # never did, so they get a product-less profile of their own kind.
          if refused.any?
            sibling = (digital ? Spree::DeliveryProfiles::Shipping : Spree::DeliveryProfiles::Digital).
                      create!(store_id: store_id, name: available_profile_name.call(store_id, legacy_profile.name))
            puts "WARNING store #{store.code}: #{refused.size} delivery methods of '#{legacy_profile.name}' do not fit its kind — " \
                 "they move to the new profile '#{sibling.name}', which serves no product until you assign some."
            refused.each do |method|
              method.update_columns(store_id: store_id, delivery_profile_id: sibling.id,
                                    delivery_origin_group_id: sibling.delivery_origin_groups.first.id)
              moved_ids << method.id
            end
          end
          settle_zones.call(moved_ids)

          puts "store #{store.code}: category '#{legacy_profile.name}' → #{digital ? 'digital' : 'shipping'} " \
               "profile #{target.id} (#{category_methods.count} linked methods)"
        end

        # Fully folded into store defaults? Nothing references the row anymore.
        legacy_profile.reload
        legacy_profile.delete if legacy_profile.store_id.nil? && Spree::Product.unscoped.where(delivery_profile_id: legacy_profile.id).none?
      end
    end

    # Methods no category took in — those of folded categories and those
    # shared across categories — serve the store's default profile, as they
    # served every product before. A Shipping profile refuses a digital
    # method, so one goes to the store's Digital profile instead.
    rehomed = 0
    Spree::DeliveryMethod.unscoped.where(delivery_profile_id: nil).find_each do |method|
      store_id = method.store_id || default_store_id
      profile = if method.fulfillment_provider == digital_provider
                  Spree::DeliveryProfiles::Digital.find_by(store_id: store_id) ||
                    (store_id && Spree::DeliveryProfiles::Digital.create!(store_id: store_id,
                                                                          name: available_profile_name.call(store_id, 'Digital')))
                else
                  Spree::DeliveryProfile.find_by(store_id: store_id, default: true)
                end
      if profile.nil?
        puts "WARNING delivery method #{method.id} (#{method.name}): it has no store to take a profile from — " \
             'it is offered for no product until you assign it one.'
        next
      end
      if profile.digital?
        puts "WARNING store #{profile.store_id}: digital delivery method #{method.id} (#{method.name}) moves to the " \
             "'#{profile.name}' profile — assign it the products it should serve."
      end

      origin_group = profile.delivery_origin_groups.first || profile.delivery_origin_groups.create!
      # The store is written with the profile, so a later change of default
      # store cannot bind the method to a store other than its profile's.
      Spree::DeliveryMethod.transaction do
        method.update_columns(store_id: store_id, delivery_profile_id: profile.id, delivery_origin_group_id: origin_group.id)
        settle_zones.call([method.id])
      end
      rehomed += 1
    end
    puts "#{rehomed} delivery methods moved to a profile of their store" if rehomed.positive?
    puts "#{zones_copied} delivery methods given a copy of their zone in their own profile" if zones_copied.positive?
    if zoneless.any?
      puts "WARNING: #{zoneless.size} delivery methods had no delivery zone and get an empty one, so they return " \
           'no rates at checkout as in 5.x. Add the countries each ships to in the admin:'
      zoneless.each { |method| puts "  - ##{method.id} #{method.name}" }
    end

    # Any product still pointing nowhere lands on its store's default.
    Spree::Store.all.find_each do |store|
      default_profile = store.default_delivery_profile
      next unless default_profile

      count = Spree::Product.unscoped.where(store_id: store.id, delivery_profile_id: nil).
        update_all(delivery_profile_id: default_profile.id)
      puts "store #{store.code}: #{count} unassigned products moved to the default profile" if count.positive?
    end

    puts 'migrate_delivery_profiles done. spree_shipping_method_categories is kept until 6.3 as the rollback reference.'
  end
end
