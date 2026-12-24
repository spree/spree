require 'spec_helper'
require 'rake'

describe '6.0 data migration tasks' do
  use_record_fixtures

  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'delivery_migration.rake')
    load Spree::Core::Engine.root.join('lib', 'tasks', 'delivery_profiles_migration.rake')
    load Spree::Core::Engine.root.join('lib', 'tasks', 'typed_adjustments_migration.rake')
    load Spree::Core::Engine.root.join('lib', 'tasks', 'carts_migration.rake')
    load Spree::Core::Engine.root.join('lib', 'tasks', 'products.rake')
    load Spree::Core::Engine.root.join('lib', 'tasks', 'store_binding_migration.rake')
    load Spree::Core::Engine.root.join('lib', 'tasks', 'fulfillment_statuses_migration.rake')
    load Spree::Core::Engine.root.join('lib', 'tasks', 'deliveries_migration.rake')
    load Spree::Core::Engine.root.join('lib', 'tasks', 'tax_zones_migration.rake')
    load Spree::Core::Engine.root.join('lib', 'tasks', 'markets.rake')
    load Spree::Core::Engine.root.join('lib', 'tasks', 'typed_stock_movements_migration.rake')
  end

  let(:store) { @default_store }

  def run_task(name)
    task = Rake::Task[name]
    task.reenable
    silence_stream($stdout) { task.invoke }
  end

  def silence_stream(stream)
    old = stream.dup
    stream.reopen(File::NULL, 'w')
    yield
  ensure
    stream.reopen(old)
  end

  # Countries and states are reference data in 6.0, so the ids legacy zone
  # members hold can only resolve against the tables an upgrading store still
  # carries — seeded here by hand, the way the tasks read them.
  def legacy_country_id(country)
    connection = ActiveRecord::Base.connection
    existing = connection.select_value("SELECT id FROM spree_countries WHERE iso = #{connection.quote(country.iso)}")
    return existing if existing

    now = connection.quote(Time.current)
    connection.insert(<<~SQL.squish)
      INSERT INTO spree_countries (iso, iso3, iso_name, name, created_at, updated_at)
      VALUES (#{connection.quote(country.iso)}, #{connection.quote(country.iso3)},
              #{connection.quote(country.name.upcase)}, #{connection.quote(country.name)}, #{now}, #{now})
    SQL
  end

  def legacy_state_id(state)
    connection = ActiveRecord::Base.connection
    country_id = legacy_country_id(state.country)
    now = connection.quote(Time.current)
    connection.insert(<<~SQL.squish)
      INSERT INTO spree_states (country_id, abbr, name, created_at, updated_at)
      VALUES (#{country_id}, #{connection.quote(state.abbr)}, #{connection.quote(state.name)}, #{now}, #{now})
    SQL
  end

  def legacy_zone_member(zone, zoneable)
    case zoneable
    when Spree::Country
      Spree::ZoneMember.create!(zone: zone, zoneable_type: 'Spree::Country', zoneable_id: legacy_country_id(zoneable))
    when Spree::State
      Spree::ZoneMember.create!(zone: zone, zoneable_type: 'Spree::State', zoneable_id: legacy_state_id(zoneable))
    end
  end

  def digital_method!(name)
    Spree::DeliveryMethod.create!(
      name: name,
      store: store,
      fulfillment_provider: 'Spree::FulfillmentProvider::Digital',
      delivery_profile: Spree::DeliveryProfiles::Digital.find_by(store: store) ||
        Spree::DeliveryProfiles::Digital.create!(store: store, name: 'E-goods'),
      calculator: Spree::Calculator::Shipping::DigitalDelivery.new
    )
  end

  describe 'spree:migrate_shipping_to_delivery' do
    let!(:order) { spree_orders(:draft) }
    let(:fulfillment) { order.fulfillments.first }
    # The StateChange model is gone; legacy rows are reached the same way the
    # task reaches them.
    let(:state_changes) { Class.new(ActiveRecord::Base) { self.table_name = 'spree_state_changes' } }

    it 'renames stored class-name strings and the shipped status' do
      fulfillment.update_columns(status: 'shipped', fulfillment_type: nil)
      state_changes.create!(stateful_type: 'Spree::Shipment', stateful_id: fulfillment.id,
                            name: 'shipment', previous_state: 'ready', next_state: 'shipped')

      run_task('spree:migrate_shipping_to_delivery')

      expect(fulfillment.reload.status).to eq('fulfilled')
      expect(fulfillment.fulfillment_type).to eq('shipping')
      change = state_changes.where(stateful_id: fulfillment.id).last
      expect(change.stateful_type).to eq('Spree::Fulfillment')
      expect(change.name).to eq('fulfillment')
      expect(change.next_state).to eq('fulfilled')
    end

    it 'marks digital-delivery methods and converts display_on' do
      digital_method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 1',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
      digital_method.calculator.destroy!
      Spree::Calculator::Shipping::DigitalDelivery.create!(calculable: digital_method)
      # A 5.x row as it arrives post-migration: storefront_visible at the
      # column default, display_on still holding the real value.
      digital_method.update_columns(fulfillment_provider: nil, storefront_visible: true, display_on: 'back_end')

      run_task('spree:migrate_shipping_to_delivery')

      digital_method.reload
      expect(digital_method.fulfillment_provider).to eq('Spree::FulfillmentProvider::Digital')
      expect(digital_method.read_attribute(:storefront_visible)).to be(false)
    end

    # The conversion is one-shot: it clears display_on as it goes, so a later
    # re-run cannot undo a visibility change an admin made in the meantime.
    it 'does not revert a later admin visibility change on re-run' do
      method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 2',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
      method.update_columns(storefront_visible: true, display_on: 'back_end')

      run_task('spree:migrate_shipping_to_delivery')
      expect(method.reload.read_attribute(:storefront_visible)).to be(false)
      expect(method.read_attribute(:display_on)).to be_nil

      method.update_columns(storefront_visible: true)
      run_task('spree:migrate_shipping_to_delivery')

      expect(method.reload.read_attribute(:storefront_visible)).to be(true)
    end

    it 'repoints legacy shipping method calculators at the delivery method' do
      method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 3',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
      calculator = method.calculator
      calculator.update_columns(calculable_type: 'Spree::ShippingMethod')
      expect(method.reload.calculator).to be_nil

      run_task('spree:migrate_shipping_to_delivery')
      run_task('spree:migrate_shipping_to_delivery')

      expect(calculator.reload.calculable_type).to eq('Spree::DeliveryMethod')
      expect(method.reload.calculator).to eq(calculator)
    end

    it 'is idempotent' do
      fulfillment.update_columns(status: 'shipped')
      run_task('spree:migrate_shipping_to_delivery')
      expect { run_task('spree:migrate_shipping_to_delivery') }.not_to raise_error
      expect(fulfillment.reload.status).to eq('fulfilled')
    end
  end

  describe 'spree:backfill_delivery_and_stock_store_ids' do
    it 'assigns the default store to unbound rows and skips bound ones' do
      bound = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 4',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
      other_store = spree_stores(:other)
      bound.update_columns(store_id: other_store.id)
      legacy_method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 5',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
      legacy_method.update_columns(store_id: nil)
      legacy_location = Spree::StockLocation.create!(
        name: 'Location 1',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false
      )
      legacy_location.update_columns(store_id: nil)

      task = Rake::Task['spree:backfill_delivery_and_stock_store_ids']
      task.reenable
      task.invoke

      expect(legacy_method.reload.store_id).to eq(@default_store.id)
      expect(legacy_location.reload.store_id).to eq(@default_store.id)
      expect(bound.reload.store_id).to eq(other_store.id)
    end

    it 'binds soft-deleted delivery methods too' do
      deleted_method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 6',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
      deleted_method.update_columns(store_id: nil, deleted_at: Time.current)

      run_task('spree:backfill_delivery_and_stock_store_ids')

      expect(Spree::DeliveryMethod.with_deleted.find(deleted_method.id).store_id).to eq(@default_store.id)
    end
  end

  describe 'spree:migrate_delivery_profiles' do
    # 5.x rows arrive store-less and kind-less; the legacy method↔category
    # m:n is read straight from the surviving table.
    let(:method_categories) { Class.new(ActiveRecord::Base) { self.table_name = 'spree_shipping_method_categories' } }

    def legacy_category!(name)
      profile = Spree::DeliveryProfiles::Shipping.create!(store: store, name: name)
      profile.update_columns(store_id: nil, type: nil)
      profile
    end

    it 'folds a non-narrowing category into the store default profile' do
      category = legacy_category!('Default Category')
      method = Spree::DeliveryMethod.create!(
        name: 'UPS Ground 7',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store
      )
      method_categories.create!(shipping_method_id: method.id, shipping_category_id: category.id)
      Spree::DeliveryMethod.unscoped.where(store: store).find_each do |delivery_method|
        method_categories.find_or_create_by!(shipping_method_id: delivery_method.id, shipping_category_id: category.id)
      end
      product = spree_products(:shirt)
      product.update_columns(delivery_profile_id: category.id)

      run_task('spree:migrate_delivery_profiles')

      expect(product.reload.delivery_profile).to eq(store.default_delivery_profile)
      expect(Spree::DeliveryProfile.exists?(category.id)).to be(false)
    end

    it 'keeps a narrowing category as a profile and moves its solely-linked method in' do
      category = legacy_category!('Oversized')
      oversized_method = Spree::DeliveryMethod.create!(
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store,
        name: 'Freight'
      )
      Spree::DeliveryMethod.create!(
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store,
        name: 'Regular'
      )
      method_categories.create!(shipping_method_id: oversized_method.id, shipping_category_id: category.id)
      product = spree_products(:shirt)
      product.update_columns(delivery_profile_id: category.id)

      run_task('spree:migrate_delivery_profiles')

      profile = Spree::DeliveryProfile.find(category.id)
      expect(profile.store).to eq(store)
      expect(profile).to be_a(Spree::DeliveryProfiles::Shipping)
      expect(oversized_method.reload.delivery_profile_id).to eq(profile.id)
      expect(product.reload.delivery_profile_id).to eq(profile.id)
    end

    it 'detects a digital-only category as a Digital profile' do
      category = legacy_category!('Digital Goods')
      digital_method = digital_method!('Downloads')
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 10',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store
      )
      method_categories.create!(shipping_method_id: digital_method.id, shipping_category_id: category.id)
      product = spree_products(:shirt)
      product.update_columns(delivery_profile_id: category.id)

      run_task('spree:migrate_delivery_profiles')

      profile = Spree::DeliveryProfile.find(category.id)
      expect(profile).to be_a(Spree::DeliveryProfiles::Digital)
      expect(product.reload.delivery_profile_id).to eq(profile.id)
    end

    # A 5.x method has no store and no profile until the upgrade gives it
    # both; the store binding runs later than this task.
    def legacy_method!(name:, digital: false)
      method = digital ? digital_method!(name) : flat_rate_method!(name)
      method.update_columns(store_id: nil, delivery_profile_id: nil, delivery_origin_group_id: nil)
      method
    end

    def flat_rate_method!(name)
      Spree::DeliveryMethod.create!(
        name: name,
        store: store,
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
    end

    context 'with 5.x methods that have no store yet' do
      without_record_fixtures

      it 'puts the methods of a folded category in the store default profile' do
        category = legacy_category!('Default Category')
        methods = [legacy_method!(name: 'Ground'), legacy_method!(name: 'Express')]
        methods.each { |method| method_categories.create!(shipping_method_id: method.id, shipping_category_id: category.id) }
        Spree::Product.create!(
          name: 'Product 1',
          sku: 'PRODUCT-1',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        ).update_columns(delivery_profile_id: category.id)

        run_task('spree:migrate_delivery_profiles')

        default_profile = store.default_delivery_profile
        methods.each do |method|
          expect(method.reload.delivery_profile_id).to eq(default_profile.id)
          expect(method.delivery_origin_group_id).to eq(default_profile.delivery_origin_groups.first.id)
        end
      end

      it 'moves the solely-linked method of a narrowing category into its profile' do
        category = legacy_category!('Oversized')
        freight = legacy_method!(name: 'Freight')
        regular = legacy_method!(name: 'Regular')
        method_categories.create!(shipping_method_id: freight.id, shipping_category_id: category.id)
        Spree::Product.create!(
          name: 'Product 2',
          sku: 'PRODUCT-2',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        ).update_columns(delivery_profile_id: category.id)

        run_task('spree:migrate_delivery_profiles')

        expect(freight.reload.delivery_profile_id).to eq(category.id)
        expect(regular.reload.delivery_profile_id).to eq(store.default_delivery_profile.id)
      end

      # In 5.x such a method was offered for no product; the default profile
      # would offer it for all of them.
      it 'keeps a category no product uses as a profile for its methods' do
        category = legacy_category!('Digital')
        digital_method = legacy_method!(digital: true, name: 'Downloads')
        legacy_method!(name: 'Ground')
        method_categories.create!(shipping_method_id: digital_method.id, shipping_category_id: category.id)

        run_task('spree:migrate_delivery_profiles')

        profile = Spree::DeliveryProfile.find(category.id)
        expect(profile).to be_a(Spree::DeliveryProfiles::Digital)
        expect(profile.store).to eq(store)
        expect(digital_method.reload.delivery_profile_id).to eq(profile.id)
      end

      # A Shipping profile refuses a digital method.
      it 'puts a digital method of a folded category in a Digital profile' do
        category = legacy_category!('Default Category')
        ground = legacy_method!(name: 'Ground')
        digital_method = legacy_method!(digital: true, name: 'Downloads')
        [ground, digital_method].each { |method| method_categories.create!(shipping_method_id: method.id, shipping_category_id: category.id) }
        Spree::Product.create!(
          name: 'Product 3',
          sku: 'PRODUCT-3',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        ).update_columns(delivery_profile_id: category.id)

        run_task('spree:migrate_delivery_profiles')

        expect(ground.reload.delivery_profile_id).to eq(store.default_delivery_profile.id)
        expect(digital_method.reload.delivery_profile).to be_a(Spree::DeliveryProfiles::Digital)
        expect(digital_method.delivery_profile.store).to eq(store)
        expect(digital_method).to be_valid
      end

      it 'does not let a deleted method change the kind of a digital category' do
        category = legacy_category!('Digital')
        digital_method = legacy_method!(digital: true, name: 'Downloads')
        retired = legacy_method!(name: 'Retired post')
        retired.update_columns(deleted_at: Time.current)
        legacy_method!(name: 'Ground')
        [digital_method, retired].each { |method| method_categories.create!(shipping_method_id: method.id, shipping_category_id: category.id) }

        run_task('spree:migrate_delivery_profiles')

        expect(Spree::DeliveryProfile.find(category.id)).to be_a(Spree::DeliveryProfiles::Digital)
      end

      it 'does not let a deleted method make a category narrow' do
        category = legacy_category!('Default Category')
        method = legacy_method!(name: 'Ground')
        legacy_method!(name: 'Retired').update_columns(deleted_at: Time.current)
        method_categories.create!(shipping_method_id: method.id, shipping_category_id: category.id)
        product = Spree::Product.create!(
          name: 'Product 4',
          sku: 'PRODUCT-4',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        )
        product.update_columns(delivery_profile_id: category.id)

        run_task('spree:migrate_delivery_profiles')

        expect(product.reload.delivery_profile).to eq(store.default_delivery_profile)
        expect(method.reload.delivery_profile_id).to eq(store.default_delivery_profile.id)
      end

      it 'stores the store it chose on every method it gives a profile' do
        category = legacy_category!('Oversized')
        freight = legacy_method!(name: 'Freight')
        regular = legacy_method!(name: 'Regular')
        method_categories.create!(shipping_method_id: freight.id, shipping_category_id: category.id)
        Spree::Product.create!(
          name: 'Product 5',
          sku: 'PRODUCT-5',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        ).update_columns(delivery_profile_id: category.id)

        run_task('spree:migrate_delivery_profiles')

        expect([freight.reload.store_id, regular.reload.store_id]).to eq([store.id, store.id])
      end

      # The full method set would fold it, and the default profile would then
      # offer methods 5.x offered for no product.
      it 'keeps a category no product uses even when it holds every method' do
        category = legacy_category!('Unused')
        ground = legacy_method!(name: 'Ground')
        method_categories.create!(shipping_method_id: ground.id, shipping_category_id: category.id)

        run_task('spree:migrate_delivery_profiles')

        expect(ground.reload.delivery_profile_id).to eq(category.id)
        expect(Spree::DeliveryProfile.find(category.id)).to have_attributes(store_id: store.id, default: false)
      end

      it 'routes a deleted method the profile kind refuses to a profile of its own kind' do
        category = legacy_category!('Digital')
        digital_method = legacy_method!(digital: true, name: 'Downloads')
        retired = legacy_method!(name: 'Retired post')
        retired.update_columns(deleted_at: Time.current)
        legacy_method!(name: 'Ground')
        [digital_method, retired].each { |method| method_categories.create!(shipping_method_id: method.id, shipping_category_id: category.id) }

        run_task('spree:migrate_delivery_profiles')

        expect(retired.reload.delivery_profile_id).to eq(store.default_delivery_profile.id)
      end

      it 'names a new Digital profile around a kept category already called Digital' do
        category = legacy_category!('Digital')
        ground = legacy_method!(name: 'Ground')
        legacy_method!(name: 'Express')
        method_categories.create!(shipping_method_id: ground.id, shipping_category_id: category.id)
        Spree::Product.create!(
          name: 'Product 6',
          sku: 'PRODUCT-6',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        ).update_columns(delivery_profile_id: category.id)
        digital_method = legacy_method!(digital: true, name: 'Downloads')
        # The one digital_method! made; a 5.x store has none.
        Spree::DeliveryProfiles::Digital.where(store: store).find_each(&:destroy!)

        run_task('spree:migrate_delivery_profiles')

        expect(Spree::DeliveryProfile.find(category.id)).to be_a(Spree::DeliveryProfiles::Shipping)
        expect(digital_method.reload.delivery_profile).to be_a(Spree::DeliveryProfiles::Digital)
        expect(digital_method.delivery_profile.name).to eq('Digital 2')
      end

      # Its products were offered nothing in 5.x; General would offer them the
      # store's other methods.
      it 'keeps a category whose methods are all deleted for its products' do
        category = legacy_category!('Retired')
        retired = legacy_method!(name: 'Retired post')
        retired.update_columns(deleted_at: Time.current)
        legacy_method!(name: 'Ground')
        method_categories.create!(shipping_method_id: retired.id, shipping_category_id: category.id)
        product = Spree::Product.create!(
          name: 'Product 7',
          sku: 'PRODUCT-7',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        )
        product.update_columns(delivery_profile_id: category.id)

        run_task('spree:migrate_delivery_profiles')

        expect(product.reload.delivery_profile_id).to eq(category.id)
        expect(Spree::DeliveryProfile.find(category.id).delivery_methods.where(deleted_at: nil)).to be_empty
      end

      it 'gives the digital method of an unused mixed category a profile with no products' do
        digital_category = legacy_category!('Downloads')
        downloads = legacy_method!(digital: true, name: 'Download')
        method_categories.create!(shipping_method_id: downloads.id, shipping_category_id: digital_category.id)
        Spree::Product.create!(
          name: 'Product 8',
          sku: 'PRODUCT-8',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        ).update_columns(delivery_profile_id: digital_category.id)

        unused = legacy_category!('Unused')
        ground = legacy_method!(name: 'Ground')
        email = legacy_method!(digital: true, name: 'Email')
        [ground, email].each { |method| method_categories.create!(shipping_method_id: method.id, shipping_category_id: unused.id) }

        run_task('spree:migrate_delivery_profiles')

        expect(ground.reload.delivery_profile_id).to eq(unused.id)
        expect(email.reload.delivery_profile).to be_a(Spree::DeliveryProfiles::Digital)
        expect(email.delivery_profile_id).not_to eq(digital_category.id)
        expect(email.delivery_profile.products).to be_empty
      end

      it 'gives the digital method of a used mixed category a profile with no products' do
        digital_category = legacy_category!('Downloads')
        downloads = legacy_method!(digital: true, name: 'Download')
        method_categories.create!(shipping_method_id: downloads.id, shipping_category_id: digital_category.id)
        Spree::Product.create!(
          name: 'Product 9',
          sku: 'PRODUCT-9',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        ).update_columns(delivery_profile_id: digital_category.id)

        mixed = legacy_category!('Posters')
        ground = legacy_method!(name: 'Ground')
        email = legacy_method!(digital: true, name: 'Email')
        [ground, email].each { |method| method_categories.create!(shipping_method_id: method.id, shipping_category_id: mixed.id) }
        Spree::Product.create!(
          name: 'Product 10',
          sku: 'PRODUCT-10',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        ).update_columns(delivery_profile_id: mixed.id)

        run_task('spree:migrate_delivery_profiles')

        expect(ground.reload.delivery_profile_id).to eq(mixed.id)
        expect(email.reload.delivery_profile).to be_a(Spree::DeliveryProfiles::Digital)
        expect(email.delivery_profile_id).not_to eq(digital_category.id)
        expect(email.delivery_profile.products).to be_empty
      end

      it 'keeps a used category with no live methods in a store that has none either' do
        category = legacy_category!('Retired')
        retired = legacy_method!(name: 'Retired post')
        retired.update_columns(deleted_at: Time.current)
        method_categories.create!(shipping_method_id: retired.id, shipping_category_id: category.id)
        product = Spree::Product.create!(
          name: 'Product 11',
          sku: 'PRODUCT-11',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        )
        product.update_columns(delivery_profile_id: category.id)

        run_task('spree:migrate_delivery_profiles')

        expect(product.reload.delivery_profile_id).to eq(category.id)
      end

      it 'renames a kept category whose name the store default already holds in another case' do
        category = legacy_category!('Legacy general')
        category.update_columns(name: 'general')
        ground = legacy_method!(name: 'Ground')
        method_categories.create!(shipping_method_id: ground.id, shipping_category_id: category.id)

        run_task('spree:migrate_delivery_profiles')

        expect(Spree::DeliveryProfile.find(category.id).name).to eq("general (#{store.code})")
      end

      # A store on 6.0 or 6.1 converted its zones, into the default profile,
      # while no method had a profile.
      context 'when an earlier release already converted the zones' do
        let(:default_profile) { store.default_delivery_profile }
        let!(:converted_zone) do
          Spree::DeliveryZone.create!(
            store: store,
            delivery_profile: default_profile,
            name: 'North America',
            metadata: { 'migrated_from_zone_id' => 3 }
          ).tap do |delivery_zone|
            delivery_zone.members.create!(member_type: 'country', country_code: 'US')
          end
        end

        it "gives a method moved into its category's profile a copy of its zone there" do
          category = legacy_category!('Oversized')
          freight = legacy_method!(name: 'Freight')
          freight.update_columns(delivery_zone_id: converted_zone.id)
          legacy_method!(name: 'Regular')
          method_categories.create!(shipping_method_id: freight.id, shipping_category_id: category.id)
          Spree::Product.create!(
            name: 'Product 12',
            sku: 'PRODUCT-12',
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }],
            store: store
          ).update_columns(delivery_profile_id: category.id)

          run_task('spree:migrate_delivery_profiles')

          zone = freight.reload.delivery_zone
          expect(zone.delivery_profile_id).to eq(category.id)
          expect(zone.members.pluck(:country_code)).to eq(['US'])
          expect(freight).to be_valid
        end

        it 'gives methods moved one at a time into the same profile one copy of their zone' do
          ground = legacy_method!(name: 'Ground')
          express = legacy_method!(name: 'Express')
          [ground, express].each { |method| method.update_columns(delivery_zone_id: converted_zone.id) }
          Spree::DeliveryProfiles::Shipping.create!(name: 'Delivery Profile 1', store: store, default: true)

          run_task('spree:migrate_delivery_profiles')

          expect(ground.reload.delivery_zone_id).to eq(express.reload.delivery_zone_id)
          expect(ground.delivery_zone.delivery_profile_id).to eq(ground.delivery_profile_id)
        end

        it 'leaves a 6.x method without a zone shipping everywhere' do
          native = Spree::DeliveryMethod.create!(
            name: 'UPS Ground 11',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            store: store,
            delivery_profile: default_profile
          )
          native.update_columns(delivery_zone_id: nil)

          run_task('spree:migrate_delivery_profiles')

          expect(native.reload.delivery_zone_id).to be_nil
        end

        it 'gives a shipping method without a zone an empty one' do
          zoneless = legacy_method!(name: 'Zoneless')
          zoneless.update_columns(delivery_zone_id: nil)

          run_task('spree:migrate_delivery_profiles')

          expect(zoneless.reload.delivery_zone.members).to be_empty
          expect(zoneless.include?(Spree::Address.new(
                                     first_name: 'John',
                                     last_name: 'Doe',
                                     address1: '1 Lovely Street',
                                     city: 'New York',
                                     country_code: 'US',
                                     state_code: 'NY',
                                     postal_code: '10118',
                                     company: 'Company',
                                     phone: '555-555-0199'
                                   ))).to be(false)
        end
      end

      it 'leaves zone ids alone before the zones are converted' do
        method = legacy_method!(name: 'Ground')
        method.update_columns(delivery_zone_id: 987_654)

        run_task('spree:migrate_delivery_profiles')

        expect(method.reload.delivery_zone_id).to eq(987_654)
      end

      it 'finishes a category a failed run left half done' do
        category = legacy_category!('Oversized')
        freight = legacy_method!(name: 'Freight')
        legacy_method!(name: 'Regular')
        method_categories.create!(shipping_method_id: freight.id, shipping_category_id: category.id)
        Spree::Product.create!(
          name: 'Product 13',
          sku: 'PRODUCT-13',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: store
        ).update_columns(delivery_profile_id: category.id)

        failed = false
        allow_any_instance_of(Spree::DeliveryMethod).to receive(:update_columns).and_wrap_original do |original, attributes|
          next original.call(attributes) if failed

          failed = true
          raise ActiveRecord::Deadlocked
        end
        expect { run_task('spree:migrate_delivery_profiles') }.to raise_error(ActiveRecord::Deadlocked)
        expect(Spree::DeliveryProfile.find(category.id).store_id).to be_nil

        run_task('spree:migrate_delivery_profiles')

        expect(freight.reload.delivery_profile_id).to eq(category.id)
      end
    end

    it 'is idempotent' do
      category = legacy_category!('Oversized')
      method = Spree::DeliveryMethod.create!(
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store,
        name: 'Freight'
      )
      Spree::DeliveryMethod.create!(
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store,
        name: 'Regular'
      )
      method_categories.create!(shipping_method_id: method.id, shipping_category_id: category.id)
      product = spree_products(:shirt)
      product.update_columns(delivery_profile_id: category.id)

      run_task('spree:migrate_delivery_profiles')
      expect { run_task('spree:migrate_delivery_profiles') }.not_to change(Spree::DeliveryProfile, :count)
    end
  end

  describe 'spree:backfill_tax_store_ids' do
    it 'assigns the default store to unbound rows and skips bound ones' do
      other_store = spree_stores(:other)
      bound_category = Spree::TaxCategory.create!(name: 'Tax Category 1')
      bound_category.update_columns(store_id: other_store.id)
      legacy_category = Spree::TaxCategory.create!(name: 'Tax Category 2')
      legacy_category.update_columns(store_id: nil)
      legacy_rate = Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 3'),
        name: 'Tax Rate 1',
        country_code: 'US',
        amount: 0.1
      )
      legacy_rate.update_columns(store_id: nil)

      run_task('spree:backfill_tax_store_ids')

      expect(legacy_category.reload.store_id).to eq(@default_store.id)
      expect(legacy_rate.reload.store_id).to eq(@default_store.id)
      expect(bound_category.reload.store_id).to eq(other_store.id)
    end

    it 'binds soft-deleted rows too' do
      deleted_rate = Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 4'),
        name: 'Tax Rate 2',
        country_code: 'US',
        amount: 0.1
      )
      deleted_rate.destroy
      deleted_rate.update_columns(store_id: nil)

      run_task('spree:backfill_tax_store_ids')

      expect(Spree::TaxRate.with_deleted.find(deleted_rate.id).store_id).to eq(@default_store.id)
    end
  end

  describe 'spree:migrate_tax_zones' do
    let(:germany) { Spree::Country.by_iso('DE') }
    let(:france) { Spree::Country.by_iso('FR') }

    def zone_with(*zoneables)
      zone = Spree::Zone.create!(name: "Tax Zone #{Time.current.to_f}#{rand(1000)}", kind: 'country')
      zoneables.each { |zoneable| legacy_zone_member(zone, zoneable) }
      zone
    end

    def unconverted_rate(zone, **attributes)
      Spree::TaxRate.create!(
        name: 'VAT', country_code: 'US', amount: 0.1, tax_category: spree_tax_categories(:standard), **attributes
      ).tap do |rate|
        rate.update_columns(country_code: nil, state_code: nil, zone_id: zone.id)
      end
    end

    it 'copies a single-country zone onto the rate' do
      rate = unconverted_rate(zone_with(germany))

      run_task('spree:migrate_tax_zones')

      expect(rate.reload.country_code).to eq(germany.iso)
      expect(rate.state_code).to be_nil
    end

    it 'splits a multi-country zone into one rate per country' do
      rate = unconverted_rate(zone_with(germany, france), amount: 0.19)

      expect { run_task('spree:migrate_tax_zones') }.to change(Spree::TaxRate, :count).by(1)

      countries = Spree::TaxRate.where(name: rate.name).map(&:country_code)
      expect(countries).to contain_exactly(germany.iso, france.iso)
      expect(Spree::TaxRate.where(name: rate.name).map(&:amount).uniq).to eq([0.19])
    end

    it 'keeps a state member as a country and state pair' do
      state = Spree::State.new(abbr: 'BE', name: 'Berlin', country_code: germany.iso)
      rate = unconverted_rate(zone_with(state))

      run_task('spree:migrate_tax_zones')

      expect(rate.reload.country_code).to eq(germany.iso)
      expect(rate.state_code).to eq(state.abbr)
    end

    it 'leaves a memberless zone as an every-country rate' do
      rate = unconverted_rate(zone_with)

      run_task('spree:migrate_tax_zones')

      expect(rate.reload.country_code).to be_nil
    end

    it 'is idempotent' do
      unconverted_rate(zone_with(germany, france))
      run_task('spree:migrate_tax_zones')

      expect { run_task('spree:migrate_tax_zones') }.not_to change(Spree::TaxRate, :count)
    end

    context 'price rules restricted by zone' do
      let(:price_list) { Spree::PriceList.create!(name: 'Price List 1', status: 'active') }

      # A pre-upgrade row: ZoneRule-typed with zone ids in its preferences.
      # Written with update_columns because 6.0 code never creates such rows.
      def legacy_rule(zone, list: price_list)
        Spree::PriceRules::MarketRule.create!(price_list: list).tap do |rule|
          rule.update_columns(
            type: 'Spree::PriceRules::ZoneRule',
            preferences: { zone_ids: [zone.id.to_s] }
          )
        end
      end

      def market_for(*countries)
        Spree::Market.create!(
          name: 'Market 1',
          currency: 'USD',
          default_locale: 'en',
          store: price_list.store,
          countries: countries
        )
      end

      it 'converts a rule whose zone matches a market exactly' do
        market = market_for(germany, france)
        rule = legacy_rule(zone_with(germany, france))

        run_task('spree:migrate_tax_zones')

        rule.reload
        expect(rule.type).to eq('Spree::PriceRules::MarketRule')
        expect(rule.preferred_market_ids.map(&:to_s)).to eq([market.id.to_s])
        expect(price_list.reload.status).to eq('active')
      end

      # A state-level zone resolves to its states' countries before matching.
      it 'matches a state-level zone through its country' do
        market = market_for(germany)
        state = Spree::State.new(abbr: 'BE', name: 'Berlin', country_code: germany.iso)
        rule = legacy_rule(zone_with(state))

        run_task('spree:migrate_tax_zones')

        rule.reload
        expect(rule.type).to eq('Spree::PriceRules::MarketRule')
        expect(rule.preferred_market_ids.map(&:to_s)).to eq([market.id.to_s])
      end

      it 'deactivates the list and removes the rule when no market matches' do
        market_for(germany)
        rule = legacy_rule(zone_with(germany, france))

        run_task('spree:migrate_tax_zones')

        expect(Spree::PriceRule.exists?(rule.id)).to be(false)
        expect(price_list.reload.status).to eq('inactive')
      end

      # A zone that was deleted or memberless resolves to nothing — the one
      # outcome that must never widen the list to every buyer.
      it 'deactivates a list whose zones resolve to no country' do
        rule = legacy_rule(zone_with)

        run_task('spree:migrate_tax_zones')

        expect(Spree::PriceRule.exists?(rule.id)).to be(false)
        expect(price_list.reload.status).to eq('inactive')
      end

      it 'is idempotent over a converted row' do
        market_for(germany)
        rule = legacy_rule(zone_with(germany))

        run_task('spree:migrate_tax_zones')
        run_task('spree:migrate_tax_zones')

        expect(rule.reload.type).to eq('Spree::PriceRules::MarketRule')
        expect(price_list.reload.status).to eq('active')
      end

      it 'does not touch other rule types' do
        market_rule = Spree::PriceRules::MarketRule.create!(price_list: price_list)

        run_task('spree:migrate_tax_zones')

        expect(market_rule.reload.type).to eq('Spree::PriceRules::MarketRule')
      end
    end
  end

  describe 'spree:migrate_zones_to_delivery_zones' do
    let!(:country) { Spree::Country.by_iso('US') }
    let!(:zone) do
      Spree::Zone.create!(name: "Legacy Ship Zone #{Time.current.to_f}", kind: 'shipping').tap do |zone|
        legacy_zone_member(zone, country)
      end
    end
    let!(:delivery_method) do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 14',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
    end

    before do
      delivery_method.update_columns(delivery_zone_id: zone.id)
    end

    it 'converts referenced zones into delivery zones and re-points the methods' do
      run_task('spree:migrate_zones_to_delivery_zones')

      delivery_zone = Spree::DeliveryZone.find_by(name: zone.name)
      expect(delivery_zone).to be_present
      expect(delivery_zone.metadata['migrated_from_zone_id']).to eq(zone.id)
      expect(delivery_zone.store_id).to eq(delivery_method.store_id)
      expect(delivery_zone.delivery_profile_id).to eq(delivery_method.delivery_profile_id)
      expect(delivery_zone.members.pluck(:member_type, :country_code)).to eq([['country', country.iso]])
      expect(delivery_method.reload.delivery_zone_id).to eq(delivery_zone.id)
    end

    it 'is idempotent' do
      run_task('spree:migrate_zones_to_delivery_zones')
      expect { run_task('spree:migrate_zones_to_delivery_zones') }.not_to change(Spree::DeliveryZone, :count)
    end

    context 'when the method predates its store binding (store_id nil)' do
      before { delivery_method.update_columns(store_id: nil, delivery_profile_id: nil) }

      it 'resolves the store to the default store' do
        run_task('spree:migrate_zones_to_delivery_zones')

        delivery_zone = Spree::DeliveryZone.find_by(name: zone.name)
        expect(delivery_zone).to be_present
        expect(delivery_zone.store_id).to eq(Spree::Store.default.id)
        expect(delivery_method.reload.delivery_zone_id).to eq(delivery_zone.id)
      end
    end

    context 'when a legacy zone is split across profiles' do
      let!(:other_profile) { Spree::DeliveryProfiles::Shipping.create!(name: 'Delivery Profile 2', store: delivery_method.store) }
      let!(:digital_like) do
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 15',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          store: delivery_method.store
        )
      end
      let!(:later_method) do
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 16',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          store: delivery_method.store
        )
      end
      let!(:later_zone) { Spree::Zone.create!(name: 'Later zone', kind: 'shipping', id: id_of_second_new_delivery_zone) }

      # The split makes two delivery zones from the first legacy one; the
      # second gets the later legacy zone's id.
      def id_of_second_new_delivery_zone
        probe = Spree::DeliveryZone.create!(name: 'probe', store: delivery_method.store, delivery_profile: delivery_method.delivery_profile)
        probe.delete
        target = probe.id + 2
        while target <= zone.id || Spree::Zone.exists?(id: target)
          probe = Spree::DeliveryZone.create!(name: 'probe', store: delivery_method.store, delivery_profile: delivery_method.delivery_profile)
          probe.delete
          target = probe.id + 2
        end
        target
      end

      before do
        legacy_zone_member(later_zone, Spree::Country.by_iso('CA'))
        digital_like.update_columns(delivery_zone_id: zone.id, delivery_profile_id: other_profile.id)
        later_method.update_columns(delivery_zone_id: later_zone.id)
      end

      it 'keeps every method in the zone made from its own legacy zone' do
        run_task('spree:migrate_zones_to_delivery_zones')

        source_zone_of = ->(method) { Spree::DeliveryZone.find(method.reload.delivery_zone_id).metadata['migrated_from_zone_id'] }
        expect(source_zone_of.call(delivery_method)).to eq(zone.id)
        expect(source_zone_of.call(digital_like)).to eq(zone.id)
        expect(source_zone_of.call(later_method)).to eq(later_zone.id)
      end

      it 'leaves nothing behind when a run fails, so the rerun converts every zone' do
        calls = 0
        allow(Spree::DeliveryZone).to receive(:create!).and_wrap_original do |original, *args, **kwargs|
          calls += 1
          raise ActiveRecord::Deadlocked if calls == 3

          original.call(*args, **kwargs)
        end

        expect { run_task('spree:migrate_zones_to_delivery_zones') }.to raise_error(ActiveRecord::Deadlocked)
        expect(Spree::DeliveryZone.all.map { |delivery_zone| delivery_zone.metadata&.dig('migrated_from_zone_id') }.compact).to be_empty
        expect(later_method.reload.delivery_zone_id).to eq(later_zone.id)

        run_task('spree:migrate_zones_to_delivery_zones')

        expect(Spree::DeliveryZone.find(later_method.reload.delivery_zone_id).metadata['migrated_from_zone_id']).to eq(later_zone.id)
      end
    end

    context 'with a method that has no zone' do
      let(:method_categories) { Class.new(ActiveRecord::Base) { self.table_name = 'spree_shipping_method_categories' } }
      let!(:zoneless) do
        Spree::DeliveryMethod.create!(
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          name: 'Zoneless method'
        ).tap { |method| method.update_columns(delivery_zone_id: nil) }
      end

      # 5.x required a shipping category on every method.
      def from_5x!(method)
        method_categories.create!(shipping_method_id: method.id, shipping_category_id: method.delivery_profile_id)
      end

      before { from_5x!(zoneless) }

      # 5.x matched no address for it; 6.0 would match every one.
      it 'gives it an empty zone, so it still ships nowhere' do
        run_task('spree:migrate_zones_to_delivery_zones')

        empty_zone = zoneless.reload.delivery_zone
        expect(empty_zone).to have_attributes(name: 'No destinations (Zoneless method)', delivery_profile_id: zoneless.delivery_profile_id)
        expect(empty_zone.members).to be_empty
        expect(zoneless.include?(Spree::Address.new(
                                   first_name: 'John',
                                   last_name: 'Doe',
                                   address1: '2 Lovely Street',
                                   city: 'New York',
                                   country_code: 'US',
                                   state_code: 'NY',
                                   postal_code: '10118',
                                   company: 'Company',
                                   phone: '555-555-0199'
                                 ))).to be(false)
      end

      it 'gives each such method its own zone, so adding countries for one enables no other' do
        other = Spree::DeliveryMethod.create!(
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          name: 'Other zoneless',
          store: zoneless.store
        )
        other.update_columns(delivery_zone_id: nil, delivery_profile_id: zoneless.delivery_profile_id,
                             delivery_origin_group_id: zoneless.delivery_origin_group_id)
        from_5x!(other)

        run_task('spree:migrate_zones_to_delivery_zones')

        expect(other.reload.delivery_zone_id).not_to eq(zoneless.reload.delivery_zone_id)
      end

      it 'leaves a 6.x method without a zone shipping everywhere, as its merchant chose' do
        native = Spree::DeliveryMethod.create!(
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          name: 'Ships everywhere'
        ).tap { |method| method.update_columns(delivery_zone_id: nil) }

        run_task('spree:migrate_zones_to_delivery_zones')

        expect(native.reload.delivery_zone_id).to be_nil
      end

      it 'names it in a warning' do
        expect { Rake::Task['spree:migrate_zones_to_delivery_zones'].tap(&:reenable).invoke }.
          to output(/WARNING: 1 delivery methods had no delivery zone.*Zoneless method/m).to_stdout
      end

      it 'is idempotent' do
        run_task('spree:migrate_zones_to_delivery_zones')
        expect { run_task('spree:migrate_zones_to_delivery_zones') }.not_to change(Spree::DeliveryZone, :count)
      end
    end

    it 'leaves a digital method without a zone, since it checks none' do
      digital_method = digital_method!('Downloads')
      digital_method.update_columns(delivery_zone_id: nil)

      run_task('spree:migrate_zones_to_delivery_zones')

      expect(digital_method.reload.delivery_zone_id).to be_nil
    end
  end

  describe 'PromoteShippingCategoriesToDeliveryProfiles#copy_first_zone_onto_methods' do
    let(:connection) { ActiveRecord::Base.connection }
    let(:migration) do
      require Spree::Core::Engine.root.join('db/migrate/20260809150001_promote_shipping_categories_to_delivery_profiles.rb').to_s
      PromoteShippingCategoriesToDeliveryProfiles.new
    end
    let(:stored_method) do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 20',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      )
    end
    let(:unbound_method) do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 21',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
      ).tap { |method| method.update_columns(store_id: nil) }
    end

    # DDL commits implicitly on MySQL, so the table is created and dropped
    # outside the per-example transaction.
    before(:all) do
      ActiveRecord::Base.connection.create_table :spree_delivery_method_zones, force: true do |t|
        t.references :delivery_method, null: false
        t.references :delivery_zone, null: false
        t.timestamps
      end
    end

    after(:all) { ActiveRecord::Base.connection.drop_table :spree_delivery_method_zones, if_exists: true }

    it 'copies the first linked zone onto every method, including those without a store' do
      now = Time.current
      [[stored_method.id, 11], [unbound_method.id, 21], [unbound_method.id, 22]].each do |method_id, zone_id|
        connection.insert(
          'INSERT INTO spree_delivery_method_zones (delivery_method_id, delivery_zone_id, created_at, updated_at) ' \
          "VALUES (#{method_id}, #{zone_id}, '#{now.to_fs(:db)}', '#{now.to_fs(:db)}')"
        )
      end

      silence_stream($stdout) { migration.send(:copy_first_zone_onto_methods) }

      expect(stored_method.reload.delivery_zone_id).to eq(11)
      expect(unbound_method.reload.delivery_zone_id).to eq(21)
    end
  end

  describe 'spree:migrate_adjustments_to_typed_rows' do
    let!(:order) { spree_orders(:placed) }
    let(:line_item) { order.line_items.first }
    let(:legacy) { Class.new(ActiveRecord::Base) { self.table_name = 'spree_adjustments' } }

    before do
      order.tax_lines.delete_all
      order.discounts.delete_all
      order.fees.delete_all
    end

    it 'maps tax, promotion and sourceless rows onto typed tables without touching totals' do
      tax_rate = Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 5'),
        name: 'Tax Rate 3',
        country_code: 'US',
        amount: 0.1
      )
      promotion = Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'Legacy promo', code: 'LEGACY')
      action = Spree::Promotion::Actions::CreateItemAdjustments.create!(promotion: promotion)

      legacy.create!(order_id: order.id, adjustable_type: 'Spree::LineItem', adjustable_id: line_item.id,
                     source_type: 'Spree::TaxRate', source_id: tax_rate.id, amount: 1.5, label: 'Tax 10%',
                     eligible: true, included: false)
      legacy.create!(order_id: order.id, adjustable_type: 'Spree::LineItem', adjustable_id: line_item.id,
                     source_type: 'Spree::PromotionAction', source_id: action.id, amount: -2, label: 'Promo',
                     eligible: true, included: false)
      legacy.create!(order_id: order.id, adjustable_type: 'Spree::Order', adjustable_id: order.id,
                     source_type: nil, source_id: nil, amount: 3, label: 'Handling', eligible: true, included: false)

      order.update_columns(discount_total: -2, additional_tax_total: 1.5)
      totals_before = order.reload.attributes.slice('total', 'discount_total', 'additional_tax_total')

      run_task('spree:migrate_adjustments_to_typed_rows')

      tax_line = Spree::TaxLine.find_by(order_id: order.id)
      expect(tax_line.amount).to eq(1.5)
      expect(tax_line.rate).to eq(0.1)
      expect(tax_line.line_item_id).to eq(line_item.id)

      discount = Spree::Discount.find_by(order_id: order.id)
      expect(discount.amount).to eq(-2)
      expect(discount.kind).to eq('promotion')
      expect(discount.code).to eq('legacy')

      fee = Spree::Fee.find_by(order_id: order.id)
      expect(fee.amount).to eq(3)
      expect(fee.kind).to eq('surcharge')
      expect(order.reload.fee_total).to eq(3)

      expect(order.reload.attributes.slice('total', 'discount_total', 'additional_tax_total')).to eq(totals_before)
      expect(order.metadata['typed_adjustments_frozen']).to be_nil
    end

    it 'freezes orders whose typed sums do not reconcile' do
      legacy.create!(order_id: order.id, adjustable_type: 'Spree::LineItem', adjustable_id: line_item.id,
                     source_type: 'Spree::PromotionAction', source_id: nil, amount: -2, label: 'Ghost promo',
                     eligible: true, included: false)
      order.update_columns(discount_total: -10)

      run_task('spree:migrate_adjustments_to_typed_rows')

      expect(order.reload.metadata['typed_adjustments_frozen']).to eq('totals_do_not_reconcile')
    end

    it 'skips orders that already carry typed rows' do
      Spree::Fee.create!(kind: 'handling', order: order, amount: 1, label: 'Existing')
      legacy.create!(order_id: order.id, adjustable_type: 'Spree::Order', adjustable_id: order.id,
                     source_type: nil, source_id: nil, amount: 3, label: 'Handling', eligible: true, included: false)

      expect { run_task('spree:migrate_adjustments_to_typed_rows') }.not_to change { Spree::Fee.where(order_id: order.id).count }
    end
  end

  describe 'spree:migrate_incomplete_orders_to_carts' do
    let!(:incomplete_order) do
      spree_orders(:draft).tap do |order|
        order.update_columns(completed_at: nil, status: 'draft')
      end
    end
    let!(:completed_order) { spree_orders(:placed) }

    it 'converts incomplete orders into carts and re-owns their records' do
      line_item_ids = incomplete_order.line_items.ids
      token = incomplete_order.token
      order_id = incomplete_order.id
      address_ids = incomplete_order.slice(:ship_address_id, :bill_address_id)

      run_task('spree:migrate_incomplete_orders_to_carts')

      cart = Spree::Cart.find_by(token: token)
      expect(cart).to be_present
      expect(cart.store_id).to eq(store.id)
      expect(address_ids.values).to all(be_present)
      expect(cart.slice(:ship_address_id, :bill_address_id)).to eq(address_ids)
      expect(cart.line_items.ids).to match_array(line_item_ids)
      expect(Spree::LineItem.where(id: line_item_ids).pluck(:order_id).uniq).to eq([nil])
      expect(Spree::Order.unscoped.exists?(order_id)).to be(false)
    end

    context 'with an order of another store' do
      # A store of its own, so the markets made here never touch the shared
      # default store.
      let(:other_store) { spree_stores(:other) }
      let!(:other_order) do
        Spree::Order.create!(
          store: other_store, email: 'buyer@example.com', ship_address: spree_addresses(:home), bill_address: spree_addresses(:office)
        ).tap do |order|
          order.update_columns(completed_at: nil, status: 'draft', locale: nil)
        end
      end

      it 'gives an order with no locale the locale of its market' do
        other_order.ship_address.update_columns(country_code: 'DE')
        other_order.update_columns(market_id: Spree::Market.create!(
          name: 'Europe',
          currency: 'EUR',
          default_locale: 'de',
          tax_inclusive: true,
          store: other_store,
          countries: [Spree::Country.by_iso('DE')]
        ).id)
        token = other_order.token

        run_task('spree:migrate_incomplete_orders_to_carts')

        cart = Spree::Cart.find_by(token: token)
        expect(cart).to be_present
        expect(cart.locale).to eq('de')
        expect(Spree::Order.unscoped.exists?(other_order.id)).to be(false)
      end

      it "takes the market of the order's own store, not the default store's" do
        other_store.default_market.update_columns(default_locale: 'de')
        other_order.update_columns(market_id: nil)
        token = other_order.token

        run_task('spree:migrate_incomplete_orders_to_carts')

        cart = Spree::Cart.find_by(token: token)
        expect(cart.market_id).to eq(other_store.default_market.id)
        expect(cart.locale).to eq('de')
      end

      it "takes the store's first market when none is marked default" do
        market = other_store.default_market
        market.update_columns(default: false)
        other_order.update_columns(market_id: nil)

        run_task('spree:migrate_incomplete_orders_to_carts')

        expect(Spree::Cart.find_by(token: other_order.token).market_id).to eq(market.id)
      end

      it "takes the store's market in the order's currency when none serves the address" do
        eu = Spree::Market.create!(
          name: 'Europe',
          currency: 'EUR',
          default_locale: 'de',
          tax_inclusive: true,
          store: other_store,
          countries: [Spree::Country.by_iso('DE')]
        )
        other_order.update_columns(currency: 'EUR', market_id: Spree::Store.create!(
          name: 'Other Store 1',
          code: 'other-1',
          url: 'other1.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP'
        ).default_market.id)
        other_order.ship_address.update_columns(country_code: 'JP')

        run_task('spree:migrate_incomplete_orders_to_carts')

        expect(Spree::Cart.find_by(token: other_order.token).market_id).to eq(eu.id)
      end

      it 'replaces a market that belongs to another store' do
        other_order.update_columns(market_id: Spree::Store.create!(
          name: 'Other Store 2',
          code: 'other-2',
          url: 'other2.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP'
        ).default_market.id)

        run_task('spree:migrate_incomplete_orders_to_carts')

        expect(Spree::Cart.find_by(token: other_order.token).market_id).to eq(other_store.default_market.id)
      end

      context 'when another market of the store serves the ship address' do
        let(:germany) { Spree::Country.by_iso('DE') }

        before { other_order.ship_address.update_columns(country_code: 'DE') }

        it 'gives a market-less order that market' do
          market = Spree::Market.create!(
            name: 'Market 4',
            default_locale: 'en',
            store: other_store,
            currency: other_order.currency,
            countries: [germany]
          )
          other_order.update_columns(market_id: nil)

          run_task('spree:migrate_incomplete_orders_to_carts')

          expect(Spree::Cart.find_by(token: other_order.token).market_id).to eq(market.id)
        end

        it 'moves an order off a market that does not serve the address' do
          market = Spree::Market.create!(
            name: 'Market 5',
            default_locale: 'en',
            store: other_store,
            currency: other_order.currency,
            countries: [germany]
          )
          other_order.update_columns(market_id: other_store.default_market.id)

          run_task('spree:migrate_incomplete_orders_to_carts')

          expect(Spree::Cart.find_by(token: other_order.token).market_id).to eq(market.id)
        end

        it "keeps the order's market when that market's currency differs from the order's" do
          Spree::Market.create!(
            name: 'Europe',
            currency: 'EUR',
            default_locale: 'de',
            tax_inclusive: true,
            store: other_store,
            countries: [germany]
          )
          other_order.update_columns(market_id: other_store.default_market.id)

          run_task('spree:migrate_incomplete_orders_to_carts')

          expect(Spree::Cart.find_by(token: other_order.token).market_id).to eq(other_store.default_market.id)
        end
      end

      it "keeps only the first line of a failure's message in the abort" do
        error = ActiveRecord::NotNullViolation.new("PG::NotNullViolation: null value\nDETAIL: Failing row contains (buyer@example.com)")
        allow_any_instance_of(Spree::Cart).to receive(:save!).and_raise(error)
        task = Rake::Task['spree:migrate_incomplete_orders_to_carts'].tap(&:reenable)

        expect { task.invoke }.
          to raise_error(SystemExit).
          and output(/null value/).to_stdout.
          and output(satisfy { |text| text.include?('null value') && text.exclude?('buyer@example.com') }).to_stderr
      end

      context 'when the store has no market' do
        before do
          other_order.update_columns(market_id: nil)
          Spree::Market.where(store_id: other_store.id).update_all(deleted_at: Time.current)
        end

        it 'leaves the order for a retry and stops the upgrade' do
          task = Rake::Task['spree:migrate_incomplete_orders_to_carts'].tap(&:reenable)

          expect { task.invoke }.
            to raise_error(SystemExit).
            and output(/store #{other_store.id} has no market/).to_stdout.
            and output(/1 order\(s\) could not be converted \(#{other_order.number}: .*has no market\).*SKIP_FAILED_ROWS=true/).to_stderr
          expect(Spree::Cart.find_by(token: other_order.token)).to be_nil
          expect(Spree::Order.unscoped.exists?(other_order.id)).to be(true)
        end

        it 'records the orders a run that skips failures left behind' do
          run = Spree::MaintenanceTasks::Start.call(
            task_name: Spree::MaintenanceTasks::Upgrade::IncompleteOrdersToCarts.name,
            arguments: { 'skip_failed_rows' => true },
            initiated_via: 'cli',
            inline: true
          ).value.reload

          expect(run).to be_succeeded
          expect(run.tallies).to include('orders_left_unconverted' => 1)
        end

        it 'carries on with SKIP_FAILED_ROWS=true' do
          old = ENV.fetch('SKIP_FAILED_ROWS', nil)
          ENV['SKIP_FAILED_ROWS'] = 'true'
          begin
            expect { run_task('spree:migrate_incomplete_orders_to_carts') }.not_to raise_error
            expect(Spree::Order.unscoped.exists?(other_order.id)).to be(true)
            expect(Spree::Cart.find_by(token: incomplete_order.token)).to be_present
          ensure
            old.nil? ? ENV.delete('SKIP_FAILED_ROWS') : ENV['SKIP_FAILED_ROWS'] = old
          end
        end
      end
    end

    it 'leaves completed orders untouched' do
      run_task('spree:migrate_incomplete_orders_to_carts')

      expect(Spree::Order.unscoped.exists?(completed_order.id)).to be(true)
      expect(completed_order.reload.completed_at).to be_present
    end

    it 'is idempotent' do
      run_task('spree:migrate_incomplete_orders_to_carts')
      expect { run_task('spree:migrate_incomplete_orders_to_carts') }.not_to change(Spree::Cart, :count)
    end
  end

  describe 'spree:markets:migrate_checkout_zones' do
    let(:legacy_store) { spree_stores(:other) }
    let(:zone) { Spree::Zone.create!(name: 'Checkout Zone', kind: 'country') }

    before do
      legacy_zone_member(zone, Spree::Country.by_iso('DE'))
      legacy_zone_member(zone, Spree::Country.by_iso('FR'))
      legacy_store.markets.delete_all
      legacy_store.update_column(:checkout_zone_id, zone.id)
    end

    it 'turns the checkout zone into a default market once' do
      expect do
        run_task('spree:markets:migrate_checkout_zones')
        run_task('spree:markets:migrate_checkout_zones')
      end.to change { legacy_store.markets.count }.from(0).to(1)

      legacy_store.reload
      market = legacy_store.markets.first
      expect(market).to be_default
      expect(market.country_codes).to eq(%w[DE FR])
      expect(legacy_store.read_attribute(:checkout_zone_id)).to be_nil
    end
  end

  describe 'spree:markets:backfill_tax_inclusive' do
    let(:tax_store) { spree_stores(:other) }
    let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 6', store: tax_store) }
    let!(:market) do
      Spree::Market.create!(
        name: 'Market 7',
        currency: 'USD',
        default_locale: 'en',
        store: tax_store,
        countries: [Spree::Country.by_iso('DE')]
      )
    end

    def legacy_rate(country_code, included:)
      Spree::TaxRate.create!(
        name: "Tax Rate #{SecureRandom.hex(3)}",
        amount: 0.1,
        store: tax_store,
        tax_category: tax_category,
        country_code: country_code,
        included_in_price: included
      )
    end

    it 'includes tax in the prices of a market whose rates were included in the price' do
      legacy_rate('DE', included: true)
      legacy_rate(nil, included: true)

      run_task('spree:markets:backfill_tax_inclusive')

      expect(market.reload).to be_tax_inclusive
    end

    it 'adds tax on top in a market whose rates were added on top' do
      market.update_column(:tax_inclusive, true)
      legacy_rate('DE', included: false)

      run_task('spree:markets:backfill_tax_inclusive')

      expect(market.reload).not_to be_tax_inclusive
    end

    it 'leaves a market whose rates mixed the two for the merchant to set' do
      market.update_column(:tax_inclusive, true)
      legacy_rate('DE', included: false)
      legacy_rate(nil, included: true)

      run_task('spree:markets:backfill_tax_inclusive')

      expect(market.reload).to be_tax_inclusive
    end

    it "reads only the market's own store's rates" do
      Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 7', store: store),
        name: 'Tax Rate 5',
        amount: 0.1,
        store: store,
        country_code: 'DE',
        included_in_price: true
      )

      run_task('spree:markets:backfill_tax_inclusive')

      expect(market.reload).not_to be_tax_inclusive
    end

    it 'stops while some rates have no store yet' do
      legacy_rate('DE', included: true).update_column(:store_id, nil)

      expect { run_task('spree:markets:backfill_tax_inclusive') }.
        to raise_error(SystemExit, /spree:backfill_tax_store_ids/).and output.to_stderr
      expect(market.reload).not_to be_tax_inclusive
    end

    # Every upgrade walks every manifest, so this runs again on later upgrades.
    it 'reads each old flag once, so running again keeps what the merchant set since' do
      rate = legacy_rate('DE', included: true)
      run_task('spree:markets:backfill_tax_inclusive')
      market.update_column(:tax_inclusive, false)

      run_task('spree:markets:backfill_tax_inclusive')

      expect(rate.reload.included_in_price).to be_nil
      expect(market.reload).not_to be_tax_inclusive
    end

    it 'leaves a market alone whose rates were all created after the upgrade' do
      market.update_column(:tax_inclusive, true)
      Spree::TaxRate.create!(name: 'Tax Rate 6', amount: 0.1, store: tax_store, tax_category: tax_category, country_code: 'DE')

      run_task('spree:markets:backfill_tax_inclusive')

      expect(market.reload).to be_tax_inclusive
    end
  end

  describe 'spree:product_types:backfill' do
    it 'assigns store-less product types to the default store' do
      product_type = Spree::ProductType.create!(name: "Orphan #{Time.current.to_f}")
      product_type.update_columns(store_id: nil)

      run_task('spree:product_types:backfill')

      expect(product_type.reload.store_id).to eq(Spree::Store.default.id)
    end
  end

  describe 'spree:repair_cart_fulfillment_item_orders' do
    it 'detaches cart-phase items from orders they never belonged to' do
      stranger = spree_orders(:empty)
      cart = spree_carts(:empty)
      Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: spree_variants(:shirt))
      line_item = cart.line_items.reload.first
      fulfillment = Spree::Fulfillment.create!(cart: cart, stock_location: spree_stock_locations(:warehouse))
      fulfillment.fulfillment_items.create!(line_item: line_item, variant: line_item.variant, quantity: 1)
      fulfillment.fulfillment_items.update_all(order_id: stranger.id)

      run_task('spree:repair_cart_fulfillment_item_orders')

      expect(fulfillment.fulfillment_items.reload.pluck(:order_id)).to all(be_nil)
    end

    it 'leaves order-owned items alone' do
      order = spree_orders(:ready_to_ship)
      item_orders = order.fulfillments.flat_map { |f| f.fulfillment_items.pluck(:order_id) }

      run_task('spree:repair_cart_fulfillment_item_orders')

      expect(order.fulfillments.flat_map { |f| f.fulfillment_items.reload.pluck(:order_id) }).to eq(item_orders)
    end
  end

  describe 'spree:migrate_fulfillment_statuses' do
    let(:order) { spree_orders(:ready_to_ship) }

    it 'moves pending and ready onto unfulfilled' do
      pending_fulfillment = order.fulfillments.first
      pending_fulfillment.update_column(:status, 'pending')
      ready_fulfillment = Spree::Fulfillment.create!(order: order, stock_location: spree_stock_locations(:warehouse))
      ready_fulfillment.update_column(:status, 'ready')

      run_task('spree:migrate_fulfillment_statuses')

      expect(pending_fulfillment.reload.status).to eq('unfulfilled')
      expect(ready_fulfillment.reload.status).to eq('unfulfilled')
    end

    it 'treats ready_for_pickup as handed over' do
      fulfillment = order.fulfillments.first
      fulfillment.update_column(:status, 'ready_for_pickup')

      run_task('spree:migrate_fulfillment_statuses')

      expect(fulfillment.reload.status).to eq('fulfilled')
    end

    # A shipping parcel marked fulfilled was never known to have arrived, so it
    # must not be promoted to delivered.
    it 'leaves shipped fulfillments fulfilled' do
      fulfillment = order.fulfillments.first
      fulfillment.update_columns(status: 'fulfilled', fulfilled_at: Time.current)

      run_task('spree:migrate_fulfillment_statuses')

      expect(fulfillment.reload.status).to eq('fulfilled')
      expect(fulfillment.delivered_at).to be_nil
    end

    it 'recomputes the order rollup' do
      order.fulfillments.each { |fulfillment| fulfillment.update_column(:status, 'pending') }
      order.update_column(:fulfillment_status, 'ready')

      run_task('spree:migrate_fulfillment_statuses')

      expect(order.reload.fulfillment_status).to eq('unfulfilled')
    end

    it 'is idempotent' do
      order.fulfillments.first.update_column(:status, 'pending')

      run_task('spree:migrate_fulfillment_statuses')
      first_pass = order.fulfillments.map { |fulfillment| fulfillment.reload.status }

      run_task('spree:migrate_fulfillment_statuses')

      expect(order.fulfillments.map { |fulfillment| fulfillment.reload.status }).to eq(first_pass)
    end
  end

  describe 'spree:migrate_deliveries' do
    let(:order) { spree_orders(:ready_to_ship) }
    let(:fulfillment) { order.fulfillments.first }

    before do
      # A 5.6 row: the number on the fulfillment column, no delivery yet.
      fulfillment.deliveries.destroy_all
      fulfillment.update_column(:tracking, ' 1Z879E930346834440 ')
    end

    it 'gives every tracked fulfillment its primary delivery' do
      run_task('spree:migrate_deliveries')

      delivery = fulfillment.reload.primary_delivery
      expect(delivery.tracking_number).to eq('1Z879E930346834440')
      expect(delivery.carrier).to eq('ups')
      expect(delivery.status).to eq('pending')
      expect(delivery.store).to eq(store)
      expect(fulfillment.tracking).to eq('1Z879E930346834440')
    end

    it 'lands a pasted link in tracking_url' do
      fulfillment.update_column(:tracking, 'https://carrier.example/t/1')

      run_task('spree:migrate_deliveries')

      expect(fulfillment.reload.primary_delivery.read_attribute(:tracking_url)).to eq('https://carrier.example/t/1')
    end

    it 'is idempotent' do
      run_task('spree:migrate_deliveries')
      run_task('spree:migrate_deliveries')

      expect(fulfillment.reload.deliveries.count).to eq(1)
    end

    it 'skips fulfillments without a legacy number' do
      untracked = Spree::Fulfillment.create!(order: order, stock_location: spree_stock_locations(:warehouse))

      run_task('spree:migrate_deliveries')

      expect(untracked.reload.deliveries).to be_empty
    end
  end

  describe 'spree:migrate_stock_movements_to_typed_rows' do
    let(:stock_location) do
      Spree::StockLocation.create!(
        name: 'Location 3',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false
      )
    end
    let(:variant) { spree_variants(:large_mug) }
    let(:stock_level) { stock_location.stock_level_or_create(variant) }
    # The legacy authorizations table survives to 6.3 and is reached the same
    # way the task reaches it.
    let(:legacy_authorizations) { Class.new(ActiveRecord::Base) { self.table_name = 'spree_return_authorizations' } }

    # A pre-6.0 row: no kind, cause carried by the polymorphic originator.
    def legacy_movement(quantity, originator_type: nil, originator_id: nil, level: nil)
      movement = Spree::StockMovement.new(stock_level: level || stock_level, quantity: quantity)
      movement.originator_type = originator_type
      movement.originator_id = originator_id
      movement.save(validate: false)
      movement
    end

    def open_order
      spree_orders(:ready_to_ship)
    end

    # A fulfillment that already went out before the upgrade. Its departure was
    # a real departure, so it types differently from an open one's.
    def shipped_order
      order = open_order
      order.fulfillments.each { |fulfillment| fulfillment.update_columns(status: 'fulfilled') }
      order
    end

    describe 'typing the history' do
      it 'types a shipped fulfillment departure and carries its order' do
        order = shipped_order
        fulfillment = order.fulfillments.first
        movement = legacy_movement(-3, originator_type: 'Spree::Fulfillment', originator_id: fulfillment.id)

        run_task('spree:migrate_stock_movements_to_typed_rows')

        movement.reload
        expect(movement.kind).to eq('shipped')
        expect(movement.quantity).to eq(3)
        expect(movement.fulfillment_id).to eq(fulfillment.id)
        expect(movement.order_id).to eq(order.id)
      end

      # An open fulfillment never shipped, so its placement row is the promise
      # it still holds — typing it as a departure would retire that promise and
      # leave the fulfillment unable to ship or be cancelled.
      it 'types an open fulfillment departure as the allocation it was' do
        order = open_order
        fulfillment = order.fulfillments.first
        movement = legacy_movement(-3, originator_type: 'Spree::Fulfillment', originator_id: fulfillment.id)

        run_task('spree:migrate_stock_movements_to_typed_rows')

        movement.reload
        expect(movement.kind).to eq('allocated')
        expect(movement.quantity).to eq(3)
        expect(movement.fulfillment_id).to eq(fulfillment.id)
        expect(movement.order_id).to eq(order.id)
      end

      # Installs whose rows were never rewritten by migrate_shipping_to_delivery
      # still say Spree::Shipment.
      it 'accepts the pre-rename originator string' do
        fulfillment = shipped_order.fulfillments.first
        movement = legacy_movement(-1, originator_type: 'Spree::Shipment', originator_id: fulfillment.id)

        run_task('spree:migrate_stock_movements_to_typed_rows')

        expect(movement.reload.kind).to eq('shipped')
        expect(movement.fulfillment_id).to eq(fulfillment.id)
      end

      it 'types a fulfillment restock as a release' do
        fulfillment = shipped_order.fulfillments.first
        movement = legacy_movement(2, originator_type: 'Spree::Fulfillment', originator_id: fulfillment.id)

        run_task('spree:migrate_stock_movements_to_typed_rows')

        movement.reload
        expect(movement.kind).to eq('released')
        expect(movement.quantity).to eq(2)
      end

      it 'types both sides of a stock transfer' do
        transfer = Spree::StockTransfer.create!(
          store: store,
          source_location: spree_stock_locations(:warehouse),
          destination_location: spree_stock_locations(:shop)
        )
        arrival = legacy_movement(4, originator_type: 'Spree::StockTransfer', originator_id: transfer.id)
        departure = legacy_movement(-4, originator_type: 'Spree::StockTransfer', originator_id: transfer.id)

        run_task('spree:migrate_stock_movements_to_typed_rows')

        expect(arrival.reload.kind).to eq('received')
        expect(arrival.stock_transfer_id).to eq(transfer.id)
        expect(departure.reload.kind).to eq('shipped')
        expect(departure.quantity).to eq(4)
        expect(departure.stock_transfer_id).to eq(transfer.id)
      end

      # The legacy id is worthless: the returns migrator preserves the number,
      # not the id, and an authorization can become either record.
      it 'resolves a legacy return authorization by its preserved number' do
        order = spree_orders(:shipped)
        item = order.fulfillment_items.first
        return_record = Spree::Return.create!(
          order: order,
          store: store,
          stock_location: spree_stock_locations(:warehouse),
          return_line_items: [
            Spree::ReturnLineItem.new(fulfillment_item: item, line_item: item.line_item, variant: item.variant, quantity: 1)
          ]
        )
        authorization = legacy_authorizations.create!(number: return_record.number, order_id: return_record.order_id)
        movement = legacy_movement(2, originator_type: 'Spree::ReturnAuthorization', originator_id: authorization.id)

        run_task('spree:migrate_stock_movements_to_typed_rows')

        movement.reload
        expect(movement.kind).to eq('received')
        expect(movement.return_id).to eq(return_record.id)
        expect(movement.order_id).to eq(return_record.order_id)
      end

      it 'resolves an authorization that became an exchange' do
        order = spree_orders(:shipped)
        item = order.fulfillment_items.first
        exchange = Spree::Exchange.create!(
          order: order,
          store: store,
          stock_location: spree_stock_locations(:warehouse),
          exchange_line_items: [
            Spree::ExchangeLineItem.new(
              fulfillment_item: item, line_item: item.line_item, original_variant: item.variant,
              new_variant: spree_variants(:shirt), quantity: 1
            )
          ]
        )
        authorization = legacy_authorizations.create!(number: exchange.number, order_id: exchange.order_id)
        movement = legacy_movement(1, originator_type: 'Spree::ReturnAuthorization', originator_id: authorization.id)

        run_task('spree:migrate_stock_movements_to_typed_rows')

        movement.reload
        expect(movement.kind).to eq('received')
        expect(movement.exchange_id).to eq(exchange.id)
        expect(movement.return_id).to be_nil
      end

      it 'types a row with no originator as a legacy adjustment, keeping its sign' do
        movement = legacy_movement(-6)

        run_task('spree:migrate_stock_movements_to_typed_rows')

        movement.reload
        expect(movement.kind).to eq('adjusted')
        expect(movement.quantity).to eq(-6)
        expect(movement.reason).to eq('Legacy manual adjustment')
      end

      # A movement with no resolvable cause is still a true statement about
      # stock, so it is typed rather than skipped.
      it 'types an unresolvable cause by sign and leaves the cause keys empty' do
        movement = legacy_movement(-5, originator_type: 'Spree::Fulfillment', originator_id: 0)

        run_task('spree:migrate_stock_movements_to_typed_rows')

        movement.reload
        expect(movement.kind).to eq('shipped')
        expect(movement.quantity).to eq(5)
        expect(movement.fulfillment_id).to be_nil
        expect(movement.order_id).to be_nil
      end
    end

    describe 'reconciling open fulfillments' do
      let!(:order) { open_order }
      let(:fulfillment) { order.fulfillments.first }
      let(:reconciled_variant) { fulfillment.fulfillment_items.first.variant }
      let(:level) { fulfillment.stock_location.stock_level(reconciled_variant) }
      let(:quantity) { fulfillment.fulfillment_items.where(variant_id: reconciled_variant.id).sum(:quantity) }

      it 'puts the units back on the shelf and allocates them, leaving availability alone' do
        count_before = level.reload.count_on_hand
        available_before = level.available_count

        run_task('spree:migrate_stock_movements_to_typed_rows')

        level.reload
        expect(level.count_on_hand).to eq(count_before + quantity)
        expect(level.allocated_count).to eq(quantity)
        expect(level.available_count).to eq(available_before)
        expect(Spree::StockMovement.where(fulfillment_id: fulfillment.id, kind: 'allocated').sum(:quantity)).to eq(quantity)
      end

      # Backordered units need no special case: the pair of increments cancels
      # out the negative on-hand that used to represent them.
      it 'reconciles a backordered fulfillment the same way' do
        fulfillment.fulfillment_items.update_all(status: 'backordered')
        level.update_column(:count_on_hand, -quantity)
        available_before = level.reload.available_count

        run_task('spree:migrate_stock_movements_to_typed_rows')

        level.reload
        expect(level.count_on_hand).to eq(0)
        expect(level.allocated_count).to eq(quantity)
        expect(level.available_count).to eq(available_before)
      end

      it 'changes nothing on a second run' do
        run_task('spree:migrate_stock_movements_to_typed_rows')
        level.reload

        expect { run_task('spree:migrate_stock_movements_to_typed_rows') }.
          not_to change { [level.reload.count_on_hand, level.allocated_count, Spree::StockMovement.count] }
      end

      # The shape the two halves of this task meet in production, and the one
      # neither half was exercised against alone: a placed but unfulfilled order
      # whose units left the shelf at placement. A real 5.6 row carries no kind
      # and no allocation, so this strips what modern placement wrote and leaves
      # only the legacy departure behind.
      # +shelf+ is what the warehouse physically holds. Under 5.6 placement had
      # already taken the ordered units off it, so the stored count starts that
      # much lower and the migration's job is to put them back. Writing the
      # count by hand is what makes this a 5.6 fixture: a kind-less movement
      # moves no counter, so inserting the legacy row alone would leave the
      # shelf at its post-migration value and hide an inflated count.
      def legacy_placement!(shelf: 10)
        Spree::StockMovement.unscoped.where(stock_level_id: level.id).delete_all
        level.update_columns(count_on_hand: shelf - quantity, allocated_count: 0)
        legacy_movement(-quantity, originator_type: 'Spree::Fulfillment', originator_id: fulfillment.id, level: level)
      end

      context 'when the fulfillment carries a legacy placement row' do
        # Absolute counts, not deltas: the units are back on the shelf where a
        # picker would find them, promised to this fulfillment, and what a
        # customer can still buy is what it was before the upgrade.
        it 'leaves it holding its promise, with the shelf restored and availability unchanged' do
          legacy_placement!(shelf: 10)
          available_before = level.reload.available_count

          run_task('spree:migrate_stock_movements_to_typed_rows')

          level.reload
          expect(fulfillment.reload.allocated_quantities[reconciled_variant.id]).to eq(quantity)
          expect(level.count_on_hand).to eq(10)
          expect(level.allocated_count).to eq(quantity)
          expect(level.available_count).to eq(available_before)
          expect(level.available_count).to eq(10 - quantity)
        end

        # Typing the placement row as a departure used to retire the promise, so
        # dispatch found nothing to ship and the units stayed on the shelf.
        it 'can still ship its units off the shelf afterwards' do
          legacy_placement!
          run_task('spree:migrate_stock_movements_to_typed_rows')

          expect { Spree::Fulfillments::Fulfill.call(fulfillment: fulfillment.reload, notify_customer: false) }.
            to change { level.reload.count_on_hand }.by(-quantity)

          expect(level.allocated_count).to eq(0)
        end

        # And cancelling used to release nothing, stranding real stock at zero
        # availability for good.
        it 'can still be cancelled back into availability afterwards' do
          legacy_placement!
          run_task('spree:migrate_stock_movements_to_typed_rows')

          expect { Spree::Fulfillments::Cancel.call(fulfillment: fulfillment.reload, notify_provider: false) }.
            to change { level.reload.available_count }.by(quantity)

          expect(level.allocated_count).to eq(0)
        end
      end
    end
  end
end
