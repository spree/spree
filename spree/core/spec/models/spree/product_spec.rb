require 'spec_helper'

module ThirdParty
  class Extension < Spree::Base
    # nasty hack so we don't have to create a table to back this fake model
    self.table_name = 'spree_products'
  end
end

describe Spree::Product, type: :model do
  let!(:store) { Spree::Store.default }

  it_behaves_like 'metadata'
  it_behaves_like 'lifecycle events'


  describe 'after_initialize :assign_default_tax_category' do
    let!(:tax_category_1) { create(:tax_category, is_default: false) }
    let!(:tax_category_2) { create(:tax_category, is_default: true) }

    context 'when product is new' do
      let(:product) { described_class.new(store: store) }

      it 'assigns default tax category' do
        expect(product.tax_category.id).to eq(tax_category_2.id)
      end
    end

    context 'when product is persisted' do
      let(:product) { create(:product, tax_category: nil) }

      it 'does not assign default tax category' do
        expect(product.tax_category_id).to be(nil)
      end
    end
  end

  describe '#storefront_url' do
    let!(:product) { create(:product, slug: 'linen-shirt') }

    it 'is the product\'s page on the storefront, or nil without one' do
      expect(product.storefront_url('https://shop.example.com')).to eq('https://shop.example.com/products/linen-shirt')
      expect(product.storefront_url(nil)).to be_nil
    end

    # A storefront finds a translated slug only in its own locale, and the
    # link names none, so it carries the slug every locale finds.
    it 'uses the slug in the store\'s default locale', if: Spree::Product.include?(Spree::TranslatableResource) do
      Mobility.with_locale(:fr) { product.update!(name: 'Chemise en lin', slug: 'chemise-en-lin') }

      Mobility.with_locale(:fr) do
        expect(product.reload.storefront_url('https://shop.example.com')).to eq('https://shop.example.com/products/linen-shirt')
      end
    end

    it "prefixes the path with a market's country and a language" do
      market = create(:market, store: product.store, name: 'Europe', currency: 'EUR', countries: [Spree::Country.by_iso('DE')],
                               default_locale: 'de', supported_locales: %w[de fr])

      expect(product.storefront_url('https://shop.example.com', market: market, locale: 'fr')).
        to eq('https://shop.example.com/de/fr/products/linen-shirt')
    end
  end

  describe 'delivery eligibility' do
    # Eligibility comes from the delivery profile; a product without one
    # falls back to the store's default (physical) profile.
    it 'comes from the delivery profile, defaulting to physical shipping' do
      expect(create(:product)).not_to be_digital

      digital = create(:digital_product)
      expect(digital.delivery_profile).to be_a(Spree::DeliveryProfiles::Digital)
      expect(digital).to be_digital
    end
  end

  describe 'gift card' do
    it 'switches off everything that does not apply to prepaid money' do
      product = create(:product, store: store, track_inventory: true)
      product.update!(gift_card: true)

      expect(product).not_to be_discountable
      expect(product.delivery_profile).to be_a(Spree::DeliveryProfiles::Digital)
      expect(product.variants.reload.map(&:track_inventory)).to all(be(false))
    end

    it 'creates the digital delivery when the store has none' do
      Spree::DeliveryProfiles::Digital.where(store: store).destroy_all

      product = create(:product, store: store, gift_card: true)

      expect(product.delivery_profile).to be_a(Spree::DeliveryProfiles::Digital)
      expect(store.delivery_methods.where(fulfillment_provider: 'Spree::FulfillmentProvider::Digital')).to exist
    end

    it 'never tracks the stock of a denomination added later' do
      product = create(:gift_card_product, store: store)
      variant = create(:variant, product: product, track_inventory: true)

      expect(variant.reload.track_inventory).to be(false)
    end

    describe '#sold?' do
      let(:product) { create(:product, store: store) }

      it 'is false until an order holds one of its variants' do
        expect(product).not_to be_sold

        create(:line_item, product: product)

        expect(product).to be_sold
      end
    end

    it 'cannot be switched once the product has been ordered' do
      product = create(:product, store: store)
      create(:line_item, product: product)

      expect(product.update(gift_card: true)).to be(false)
      expect(product.errors.details[:gift_card]).to include(error: :already_sold)
    end

    it 'cannot carry a listing that belongs to a seller' do
      product = create(:gift_card_product, store: store)
      variant = build(:variant, product: product, seller: create(:seller, store: store))

      expect(variant).not_to be_valid
      expect(variant.errors.details[:seller]).to include(error: :gift_card_not_allowed)
    end

    it 'cannot belong to a seller' do
      product = build(:product, store: store, gift_card: true, seller: create(:seller, store: store))

      expect(product).not_to be_valid
      expect(product.errors.details[:gift_card]).to include(error: :seller_not_allowed)
    end
  end

  context 'product instance' do
    let(:product) { create(:product) }
    let(:variant) { create(:variant, product: product) }

    # Baseline: put every variant out of stock and non-backorderable.
    def all_variants_unavailable(product)
      product.reload.variants.each do |v|
        v.stock_levels.update_all(count_on_hand: 0, backorderable: false)
      end
    end

    %w[purchasable backorderable in_stock].each do |method_name|
      describe "#{method_name}?" do
        it "is false when no variant is #{method_name.humanize.downcase}" do
          variant # add a second variant alongside the default
          all_variants_unavailable(product)

          expect(product.reload.send("#{method_name}?")).to eq false
        end

        it "is true when a variant is #{method_name.humanize.downcase}" do
          variant
          all_variants_unavailable(product)

          if method_name == 'in_stock'
            variant.stock_levels.update_all(count_on_hand: 10)
          else
            variant.stock_levels.update_all(backorderable: true)
          end

          expect(product.reload.send("#{method_name}?")).to eq true
        end
      end
    end

    # Stock on a discontinued variant does not make its product buyable.
    describe '.in_stock, .out_of_stock and #in_stock?' do
      before do
        variant
        Spree::StockLevel.where(variant: Spree::Variant.where(product: product)).update_all(count_on_hand: 0, backorderable: false)
        variant.stock_levels.update_all(count_on_hand: 5)
      end

      it 'count a variant in stock' do
        expect(Spree::Product.in_stock).to include(product)
        expect(Spree::Product.out_of_stock).not_to include(product)
        expect(product.reload.in_stock?).to be(true)
      end

      it 'leave out a discontinued variant, stocked or backorderable' do
        variant.stock_levels.update_all(backorderable: true)
        variant.update_column(:discontinue_on, 1.day.ago)

        expect(Spree::Product.in_stock).not_to include(product)
        expect(Spree::Product.out_of_stock).to include(product)
        expect(product.reload.in_stock?).to be(false)
      end

      # The in-stock collection rule reads stock alone, and is refreshed when
      # stock changes, not when a discontinue date passes.
      it 'leave the collection rule\'s stock scope alone' do
        variant.update_column(:discontinue_on, 1.day.ago)

        expect(Spree::Product.in_stock_or_backorderable).to include(product)
      end

      it 'leave out a variant discontinued seconds ago, as #in_stock? does' do
        variant.update_column(:discontinue_on, 1.second.ago)

        expect(Spree::Product.in_stock).not_to include(product)
        expect(product.reload.in_stock?).to be(false)
      end

      it 'stop counting a variant once its date passes, on a product already read' do
        variant.update_column(:discontinue_on, 1.hour.from_now)
        product.reload
        expect(product.in_stock?).to be(true)

        travel_to(2.hours.from_now) { expect(product.in_stock?).to be(false) }
      end

      it 'see a restock and a depletion after a reload' do
        expect(product.in_stock?).to be(true)

        variant.stock_levels.update_all(count_on_hand: 0)
        expect(product.reload.in_stock?).to be(false)

        variant.stock_levels.update_all(count_on_hand: 3)
        expect(product.reload.in_stock?).to be(true)
      end

      it 'count a variant discontinued only later' do
        variant.update_column(:discontinue_on, 1.day.from_now)

        expect(Spree::Product.in_stock).to include(product)
      end
    end

    describe '#duplicate' do
      before do
        allow(product).to receive_messages categories: [build(:category)], store: store
      end

      it 'duplicates product' do
        duplicate_result = product.duplicate
        expect(duplicate_result).to be_success

        clone = duplicate_result.value
        expect(clone.name).to eq("COPY OF #{product.name}")
        expect(clone.slug).to eq("copy-of-#{product.slug}")
        expect(clone.default_variant.sku).to eq("COPY OF #{product.default_variant.sku}")
        expect(clone.categories).to eq(product.categories)
        expect(clone.store).to eq(product.store)
        expect(clone.images.size).to eq(product.images.size)
      end

      context 'when translations exist for another locale' do
        before do
          Mobility.with_locale(:fr) { product.name = "french name" }
          product.save!
        end

        it 'duplicates translations for all locales' do
          duplicate_result = product.duplicate
          expect(duplicate_result).to be_success

          clone = duplicate_result.value
          expect(clone.name(locale: :fr)).to eq("COPY OF #{product.name(locale: :fr)}")
        end
      end

      it 'calls #duplicate_extra' do
        expect_any_instance_of(Spree::Product).to receive(:duplicate_extra).
          with(product)
        expect(product).not_to receive(:duplicate_extra)
        product.duplicate
      end
    end

    context 'default variant' do
      context 'when a delegated attribute changed' do
        before { product.sku = 'Something changed' }

        it 'persists the default variant on save' do
          product.save
          expect(product.default_variant.reload.sku).to eq('Something changed')
        end
      end
    end

    describe '#master_id' do
      it 'returns the id of the default variant' do
        expect(product.master_id).to eq(product.default_variant_id)
      end
    end

    describe '#master' do
      before { allow(Spree::Deprecation).to receive(:warn) }

      it 'returns the default variant' do
        expect(product.master).to eq(product.default_variant)
      end

      it 'emits a deprecation warning' do
        product.master
        expect(Spree::Deprecation).to have_received(:warn).with(/Spree::Product#master is deprecated/)
      end
    end

    describe '#variants_including_master' do
      before { allow(Spree::Deprecation).to receive(:warn) }

      it 'returns the variants' do
        expect(product.variants_including_master.to_a).to eq(product.variants.to_a)
      end

      it 'emits a deprecation warning' do
        product.variants_including_master
        expect(Spree::Deprecation).to have_received(:warn).with(/Spree::Product#variants_including_master is deprecated/)
      end
    end

    context 'product has no variants' do
      describe '#destroy' do
        it 'sets deleted_at value' do
          product.destroy
          expect(product.deleted_at).not_to be_nil
          expect(product.default_variant.reload.deleted_at).not_to be_nil
        end
      end
    end

    context 'product has variants' do
      before do
        create(:variant, product: product)
      end

      describe '#destroy' do
        it 'sets deleted_at value' do
          product.destroy
          expect(product.deleted_at).not_to be_nil
          expect(product.variants.all? { |v| !v.deleted_at.nil? }).to be true
        end
      end
    end

    describe '#compare_at_price' do
      it 'delegates to the default variant' do
        product.default_variant.set_price(product.default_variant.cost_currency, 10, 20)
        expect(product.compare_at_price).to eq(20)
      end
    end

    describe '#price_in' do
      it 'shows the amount' do
        product.default_variant.set_price('USD', 10.55)
        expect(product.price_in('USD').display_amount.to_s).to eq('$10.55')
      end

      context 'with currency set to JPY' do
        before do
          product.default_variant.set_price('JPY', 11)
        end

        it 'displays the currency in yen' do
          expect(product.price_in('JPY').display_amount.to_s).to eq('¥11')
        end
      end
    end

    describe '#available?' do
      it 'is available if status is set to active' do
        product.status = 'active'
        expect(product).to be_available
      end

      it 'is not available if destroyed' do
        product.destroy
        expect(product).not_to be_available
      end

      it 'is not available when available_on is in the future' do
        product[:available_on] = 1.day.from_now

        expect(product).not_to be_available
      end
    end

    describe '#can_supply?' do
      it 'is true' do
        expect(product.can_supply?).to be(true)
      end

      it 'is false' do
        product.variants.each { |v| v.stock_levels.update_all count_on_hand: 0, backorderable: false }
        expect(product.can_supply?).to be(false)
      end
    end

    context 'variants_and_option_values' do
      let!(:high) { create(:variant, product: product) }
      let!(:low) { create(:variant, product: product) }

      before { high.option_values.delete_all }

      it 'returns only variants with option values' do
        expect(product.variants_and_option_values).to eq([low])
      end
    end

    context 'has stock movements' do
      let(:variant) { product.default_variant }
      let(:stock_level) { variant.stock_levels.first }

      it 'doesnt raise ReadOnlyRecord error' do
        Spree::StockMovement.create!(stock_level: stock_level, quantity: 1, kind: 'received')
        expect { product.destroy }.not_to raise_error
      end
    end

    describe '#discontinue_on_must_be_later_than_make_active_at' do
      before { product.make_active_at = Date.today }

      context 'make_active_at is a date earlier than discontinue_on' do
        before { product[:discontinue_on] = 5.days.from_now }

        it 'is valid' do
          expect(product).to be_valid
        end
      end

      context 'make_active_at is a date earlier than discontinue_on' do
        before { product[:discontinue_on] = 5.days.ago }

        context 'is not valid' do
          before { product.valid? }

          it { expect(product).not_to be_valid }
          it { expect(product.errors[:discontinue_on]).to include(I18n.t(:invalid_date_range, scope: 'activerecord.errors.models.spree/product.attributes.discontinue_on')) }
        end
      end

      context 'make_active_at and discontinue_on are nil' do
        before do
          product[:discontinue_on] = nil
          product.make_active_at = nil
        end

        it 'is valid' do
          expect(product).to be_valid
        end
      end
    end

    context 'hard deletion' do
      it 'doesnt raise ActiveRecordError error' do
        expect { product.really_destroy! }.not_to raise_error
      end
    end

    context 'history' do
      it 'keeps translations when product is destroyed' do
        product = create(:product)
        Mobility.with_locale(:pl) { product.update!(name: 'PL name') }

        product.destroy

        destroyed_product = Spree::Product.with_deleted.find(product.id)
        expect(Mobility.with_locale(:pl) { destroyed_product.name }).to eq('PL name')
      end
    end

    context 'memoized data' do
      let(:corrent_total_on_hand) { 5 }
      let(:incorrent_total_on_hand) { 15 }

      before do
        product.stock_levels.first.set_count_on_hand corrent_total_on_hand
        product.instance_variable_set(:@total_on_hand, incorrent_total_on_hand)
      end

      it 'resets memoized data after save' do
        product.save
        expect(product.total_on_hand).to eq corrent_total_on_hand
      end

      it 'resets memoized data reload' do
        expect(product.reload.total_on_hand).to eq corrent_total_on_hand
      end
    end

    context 'when using another locale' do
      before do
        product.update!(name: 'EN name')

        Mobility.with_locale(:pl) do
          product.update!(
            name: 'PL name',
            description: 'PL description',
            meta_title: 'PL meta title',
            meta_description: 'PL meta description',
            meta_keywords: 'PL meta keywords'
          )
        end
      end

      let(:product_pl_translation) { product.translations.find_by(locale: 'pl') }

      it 'translates product fields' do
        expect(product.name).to eq('EN name')

        expect(product_pl_translation).to be_present
        expect(product_pl_translation.name).to eq('PL name')
        expect(product_pl_translation.slug).to eq('pl-name')
        expect(product_pl_translation.description).to eq('PL description')
        expect(product_pl_translation.meta_title).to eq('PL meta title')
        expect(product_pl_translation.meta_description).to eq('PL meta description')
      end
    end
  end

  context 'promotions' do
    let(:product) { create(:product) }

    # Regression test for #4416
    describe '#possible_promotions' do
      let!(:possible_promotion) { create(:promotion, advertise: true, starts_at: 1.day.ago) }
      let!(:unadvertised_promotion) { create(:promotion, advertise: false, starts_at: 1.day.ago) }
      let!(:inactive_promotion) { create(:promotion, advertise: true, starts_at: 1.day.since) }

      before do
        product.promotion_rules.create!(promotion: possible_promotion)
        product.promotion_rules.create!(promotion: unadvertised_promotion)
        product.promotion_rules.create!(promotion: inactive_promotion)
      end

      it 'lists the promotion as a possible promotion' do
        expect(product.possible_promotions).to include(possible_promotion)
        expect(product.possible_promotions).not_to include(unadvertised_promotion)
        expect(product.possible_promotions).not_to include(inactive_promotion)
      end
    end
  end

  describe '#create' do
    let!(:product_type) { create(:product_type) }
    let!(:product) do
      build(:product, name: 'Foo', price: 1.99, product_type: product_type)
    end

    context 'when a product type with option types is supplied' do
      def build_option_type_with_values(name, values)
        values.each_with_object(create(:option_type, name: name)) do |val, ot|
          ot.option_values.create(name: val.downcase, label: val)
        end
      end

      let(:product_type) do
        size = build_option_type_with_values('size', %w(Small Medium Large))
        create(:product_type, name: 'Size', option_types: [size])
      end

      it 'adds the type option types to the product' do
        product.save
        expect(product.option_type_ids.length).to eq(1)
        expect(product.option_type_ids).to eq(product_type.option_type_ids)
        expect(product.product_option_types.pluck(:option_type_id)).to eq(product_type.option_type_ids)
      end

      it 'keeps option types the product already has (additive sync)' do
        color = create(:option_type, name: 'color')
        product.option_types = [color]

        product.save

        expect(product.option_type_ids).to match_array([color.id, *product_type.option_type_ids])
      end
    end

    context 'when a product type with categories is supplied' do
      let(:category) { create(:category) }

      before { product_type.categories << category }

      it 'adds the type categories to the product' do
        product.save
        expect(product.reload.categories).to include(category)
      end
    end

    context 'when track inventory is disabled' do
      let(:product) { build(:product, track_inventory: false) }

      it 'creates a default stock item' do
        product.save
        expect(product.default_variant.track_inventory?).to eq(false)
        expect(product.default_variant.stock_levels.count).to eq(1)
        expect(product.default_variant.stock_levels.first.count_on_hand).to eq(0)
        expect(product.default_variant.stock_levels.first.backorderable).to eq(false)
      end
    end

    context 'a simple product (no variants supplied)' do
      let(:product) { create(:empty_product) }

      it 'auto-creates a single option-less default variant' do
        expect(product.variants.count).to eq(1)
        expect(product.default_variant).to eq(product.variants.first)
        expect(product.default_variant.option_values).to be_empty
      end

      it 'persists default_variant_id' do
        expect(product.reload.default_variant_id).to eq(product.variants.first.id)
      end
    end

    context 'a product supplied with nested variants' do
      let(:product) do
        Spree.product_create_workflow.call(
          store: store,
          attributes: {
            name: 'Tee',
            variants: [
              { sku: 'TEE-S', options: [{ name: 'size', value: 'Small' }] },
              { sku: 'TEE-M', options: [{ name: 'size', value: 'Medium' }] }
            ]
          }
        ).value
      end

      it 'creates exactly the supplied variants — no phantom default' do
        expect(product.variants.pluck(:sku)).to contain_exactly('TEE-S', 'TEE-M')
      end

      it 'uses the first supplied variant as the default' do
        expect(product.reload.default_variant).to eq(product.variants.order(:position).first)
        expect(product.default_variant.sku).to eq('TEE-S')
      end
    end
  end

  # Shopify mode: `required` on a type's custom field is guidance the dashboard
  # surfaces, never a save-time rule. Spree writes a product and its custom
  # fields in two steps (importers, API clients), so enforcing at save would
  # reject the first of them — and enforcing later would break products whose
  # type gained a required field after they were created.
  describe 'required custom fields from the product type' do
    let(:definition) { create(:custom_field_definition, label: 'Material') }
    let(:product_type) { create(:product_type) }

    before do
      create(:product_type_custom_field_definition, :required, product_type: product_type,
                                                               custom_field_definition: definition)
    end

    it 'does not block creating an active product with the field missing' do
      product = build(:product, product_type: product_type, status: 'active')

      expect(product).to be_valid
      expect(product.save).to be(true)
    end

    it 'does not block activating a product with the field missing' do
      product = create(:product, product_type: product_type, status: 'draft')

      product.status = 'active'

      expect(product).to be_valid
      expect(product.save).to be(true)
    end

    it 'keeps the flag readable so the dashboard can mark the field' do
      join = product_type.product_type_custom_field_definitions.first

      expect(join.required).to be(true)
      expect(product_type.product_type_custom_field_definitions.required).to eq([join])
    end
  end

  describe 'assigning a product type to a persisted product' do
    let(:size) { create(:option_type, name: 'size') }
    let(:color) { create(:option_type, name: 'color') }
    let(:category) { create(:category) }
    let(:product_type) { create(:product_type, option_types: [size], categories: [category]) }
    let(:product) { create(:product) }

    it 'seeds the type option types and categories' do
      product.update!(product_type: product_type)

      expect(product.reload.option_types).to include(size)
      expect(product.categories).to include(category)
    end

    it 'keeps associations the product already had' do
      product.option_types << color
      product.update!(product_type: product_type)

      expect(product.reload.option_types).to match_array([color, size])
    end

    it 'seeds nothing when an unrelated attribute changes' do
      product.update!(product_type: product_type)
      product_type.option_types << create(:option_type, name: 'material')

      product.update!(name: 'Renamed')

      expect(product.reload.option_types).to match_array([size])
    end

    context 'reassigning to another type' do
      let(:other_type) { create(:product_type, name: 'Other Type', option_types: [color]) }

      it 'seeds the new type additively and removes nothing' do
        product.update!(product_type: product_type)
        product.update!(product_type: other_type)

        expect(product.reload.option_types).to match_array([size, color])
        expect(product.categories).to include(category)
      end
    end

    it 'does not seed a category from another store' do
      foreign_category = create(:category, store: create(:store))
      product_type.categories << foreign_category

      product.update!(product_type: product_type)

      expect(product.reload.categories).not_to include(foreign_category)
    end

    context 'detaching the type' do
      it 'removes nothing' do
        product.update!(product_type: product_type)
        product.update!(product_type: nil)

        expect(product.reload.option_types).to match_array([size])
        expect(product.categories).to include(category)
      end
    end
  end

  describe '#variants= on a persisted product' do
    let!(:product) { create(:product) }
    let!(:default_variant) { product.default_variant }

    context 'with an id-less, option-less entry (simple-product update)' do
      it 'updates the existing default variant in place instead of replacing it' do
        Spree.product_update_workflow.call(product: product, attributes: { variants: [{ sku: 'UPDATED-SKU' }] })
        product.reload

        # The original variant is upserted — same row, not replaced — so its id
        # (and any order-line references to it) survive.
        expect(product.default_variant.id).to eq(default_variant.id)
        expect(product.default_variant.sku).to eq('UPDATED-SKU')
        expect(product.variants.count).to eq(1)
      end
    end

    context 'with an option-bearing entry' do
      it 'builds a new variant and drops the option-less placeholder' do
        Spree.product_update_workflow.call(product: product, attributes: { variants: [{ sku: 'TEE-S', options: [{ name: 'size', value: 'Small' }] }] })
        product.reload

        expect(product.variants.pluck(:sku)).to contain_exactly('TEE-S')
        expect(product.default_variant.option_values.map(&:name)).to include('small')
        expect(Spree::Variant.find_by(id: default_variant.id)).to be_nil
      end
    end
  end

  describe '#images' do
    let(:product) { create(:product) }
    let(:file) { File.open(File.expand_path('../../fixtures/thinking-cat.jpg', __dir__)) }
    let(:params) { { viewable_id: product.default_variant.id, viewable_type: 'Spree::Variant', alt: 'position 2', position: 2 } }

    # An extension placing media on its own model registers the type; the
    # allowlist rejects unregistered constants.
    around do |example|
      original = Spree.media_viewable_types
      Spree.media_viewable_types += ['ThirdParty::Extension']
      example.run
      Spree.media_viewable_types = original
    end

    before do
      images = [
        Spree::Media.new(params),
        Spree::Media.new(params.merge(alt: 'position 1', position: 1)),
        Spree::Media.new(params.merge(viewable_type: 'ThirdParty::Extension', alt: 'position 1', position: 2))
      ]
      images.each_with_index do |image, index|
        image.attachment.attach(io: file, filename: "thinking-cat-#{index + 1}.jpg", content_type: 'image/jpeg')
        image.save!
        file.rewind # we need to do this to avoid `ActiveStorage::IntegrityError`
      end
    end

    it 'only looks for variant images' do
      expect(product.images.size).to eq(2)
    end

    it 'is sorted by position' do
      expect(product.images.pluck(:alt)).to eq(['position 1', 'position 2'])
    end
  end

  describe 'the price filter' do
    let!(:cheap) { create(:product, price: 5) }
    let!(:pricey) { create(:product, price: 500) }

    before { Spree::Current.currency = cheap.store.default_currency }

    it "filters on the default variant's base price in the current currency" do
      expect(described_class.ransack(price_gt: 100).result).to include(pricey)
      expect(described_class.ransack(price_gt: 100).result).not_to include(cheap)
    end

    it 'ignores price list prices' do
      price_list = create(:price_list, store: cheap.store)
      create(:price, variant: cheap.default_variant, price_list: price_list, amount: 900, currency: cheap.store.default_currency)

      expect(described_class.ransack(price_gt: 100).result).not_to include(cheap)
    end
  end

  describe '#total_on_hand' do
    let(:product) { create(:product) }

    it 'is infinite if track_inventory_levels is false' do
      stub_store_preferences(track_inventory_levels: false)
      expect(build(:product).total_on_hand).to eql(Float::INFINITY)
    end

    it 'is infinite if variant is on demand' do
      stub_store_preferences(track_inventory_levels: true)
      expect(build(:product, track_inventory: false).total_on_hand).to eql(Float::INFINITY)
    end

    it 'returns sum of stock items count_on_hand' do
      product.stock_levels.first.set_count_on_hand 5
      product.variants.reload # force load association
      expect(product.total_on_hand).to be(5)
    end

    it 'returns sum of stock items count_on_hand when variants are not loaded' do
      product.stock_levels.first.set_count_on_hand 5
      expect(product.reload.total_on_hand).to be(5)
    end

    # Loaded or not, the total is what a shopper can buy: units held in
    # another checkout are not on offer.
    context 'with units held in a checkout' do
      before do
        stub_store_preferences(stock_reservations_enabled: true)
        stock_level = product.stock_levels.first
        stock_level.set_count_on_hand 5
        order = create(:order)
        create(:stock_reservation, stock_level: stock_level, order: order, quantity: 2,
                                   line_item: create(:line_item, order: order, variant: stock_level.variant))
      end

      it 'subtracts them when the variants are loaded' do
        product.variants.reload
        expect(product.total_on_hand).to be(3)
      end

      it 'subtracts them when the variants are not loaded' do
        expect(product.reload.total_on_hand).to be(3)
      end
    end

    # A store that stops reserving stock may still have holds on the counter;
    # neither path counts them then.
    context 'with holds left over after the store stopped reserving stock' do
      before do
        stub_store_preferences(stock_reservations_enabled: true)
        stock_level = product.stock_levels.first
        stock_level.set_count_on_hand 5
        order = create(:order)
        create(:stock_reservation, stock_level: stock_level, order: order, quantity: 2,
                                   line_item: create(:line_item, order: order, variant: stock_level.variant))
        stub_store_preferences(stock_reservations_enabled: false)
      end

      it 'ignores them, loaded or not' do
        expect(described_class.find(product.id).total_on_hand).to be(5)
        expect(described_class.find(product.id).tap { |fresh| fresh.variants.load }.total_on_hand).to be(5)
      end
    end

    it 'subtracts units placed orders have taken, loaded or not' do
      product.stock_levels.first.update!(count_on_hand: 7, allocated_count: 2)

      expect(described_class.find(product.id).total_on_hand).to be(5)
      expect(described_class.find(product.id).tap { |fresh| fresh.variants.load }.total_on_hand).to be(5)
    end

    it 'leaves out stock at an inactive location, loaded or not' do
      product.stock_levels.first.set_count_on_hand 5
      closed = create(:stock_location, store: product.store, active: false)
      closed.stock_level_or_create(product.default_variant).update!(count_on_hand: 9)

      expect(described_class.find(product.id).total_on_hand).to be(5)
      expect(described_class.find(product.id).tap { |fresh| fresh.variants.load }.total_on_hand).to be(5)
    end
  end

  # Regression spec for https://github.com/spree/spree/issues/5588
  describe 'when duplicate SKUs are entered' do
    subject { second_product }

    let!(:first_product) { create(:product, sku: 'a-sku') }
    let(:second_product) { build(:product, sku: 'a-sku') }

    it { is_expected.to be_invalid }
  end

  describe '#discontinue!' do
    let(:product) { create(:product, sku: 'a-sku') }

    it 'archives the product as discontinued' do
      product.update_column(:updated_at, 1.day.ago)

      expect { product.discontinue! }.to change(product, :updated_at)

      product.reload
      expect(product.discontinued?).to be(true)
      expect(product.status).to eq('archived')
    end
  end

  describe '#discontinued?' do
    let(:product_live) { build(:product, sku: 'a-sku') }
    let(:product_discontinued) { build(:product, sku: 'a-sku', unpublished_at: Time.now - 1.day) }

    it 'is false' do
      expect(product_live.discontinued?).to be(false)
    end

    it 'is true' do
      expect(product_discontinued.discontinued?).to be(true)
    end
  end

  describe '#backordered?' do
    let!(:product) { create(:product) }

    it 'returns true when out of stock and backorderable' do
      expect(product.backordered?).to eq(true)
    end

    it 'returns false when out of stock and not backorderable' do
      product.stock_levels.first.update(backorderable: false)
      expect(product.backordered?).to eq(false)
    end

    it 'returns false when there is available item in stock' do
      product.stock_levels.first.update(count_on_hand: 10)
      expect(product.backordered?).to eq(false)
    end
  end

  describe '#ensure_not_in_complete_orders' do
    let!(:order) { create(:completed_order_with_totals) }
    let(:product) { create(:product) }
    let!(:line_item) { create(:line_item, order: order, variant: product.default_variant, product: product) }

    it 'adds error on product destroy' do
      expect(product.destroy).to eq false
      expect(product.errors[:base]).to include I18n.t('activerecord.errors.models.spree/product.attributes.base.cannot_destroy_if_attached_to_line_items')
    end
  end

  describe '#default_variant' do
    let(:product) { create(:product) }

    it 'stays fixed (sticky) when other variants are added, regardless of stock' do
      default = product.default_variant
      create(:variant, product: product)

      expect(product.reload.default_variant).to eq(default)
    end

    context 'when the default variant is removed' do
      let!(:other) { create(:variant, product: product) }

      it 'auto-promotes the next remaining variant' do
        product.default_variant.destroy
        product.save

        expect(product.reload.default_variant).to eq(other)
      end
    end

    context 'before the product is persisted' do
      # The FK is only set after_create, so pre-save the method falls back to the
      # in-memory variant. This keeps every delegated setter writing to a single
      # variant instead of building a new one per attribute.
      it 'converges delegated setters onto a single in-memory variant' do
        product = build(:empty_product)
        product.sku = 'PENDING'
        product.default_variant.set_price('USD', 10)
        product.weight = 2

        expect(product.variants.size).to eq(1)
        expect(product.default_variant).to eq(product.variants.first)
        expect(product.default_variant.sku).to eq('PENDING')
      end
    end
  end

  describe '#primary_media' do
    let(:product) { create(:product) }

    context 'when default variant has images' do
      let!(:image) { create(:media, viewable: product.default_variant) }

      it 'returns the default variant image' do
        expect(product.reload.primary_media).to eq(image)
      end

      context 'with variants that also have images' do
        let!(:variant) { create(:variant, product: product) }
        let!(:variant_image) { create(:media, viewable: variant) }

        it 'returns the default variant image (default variant takes priority)' do
          expect(product.reload.primary_media).to eq(image)
        end
      end
    end

    context 'when default variant has no images but variant does' do
      let!(:variant) { create(:variant, product: product) }
      let!(:variant_image) { create(:media, viewable: variant) }

      it 'returns the variant image' do
        expect(product.reload.primary_media).to eq(variant_image)
      end
    end

    context 'when no variants have images' do
      it 'returns nil' do
        expect(product.primary_media).to be_nil
      end
    end
  end

  describe '#media' do
    let(:product) { create(:product) }

    it 'returns product-level assets' do
      image = create(:media, viewable: product)
      expect(product.media).to include(image)
    end

    it 'does not include variant images' do
      variant_image = create(:media, viewable: product.default_variant)
      expect(product.media).not_to include(variant_image)
    end

    it 'is ordered by position' do
      img2 = create(:media, viewable: product, position: 2)
      img1 = create(:media, viewable: product, position: 1)
      expect(product.media.to_a).to eq([img1, img2])
    end
  end

  describe '#gallery_media' do
    let(:product) { create(:product) }

    it 'returns product media when present' do
      product_image = create(:media, viewable: product)
      create(:media, viewable: product.default_variant)
      expect(product.reload.gallery_media).to include(product_image)
    end

    it 'falls back to variant_images when no product media' do
      variant_image = create(:media, viewable: product.default_variant)
      expect(product.reload.gallery_media).to include(variant_image)
    end
  end

  describe '#update_thumbnail!' do
    let(:product) { create(:product) }

    it 'uses product media first' do
      product_image = create(:media, viewable: product)
      expect(product.reload.primary_media_id).to eq(product_image.id)
    end

    it 'falls back to variant images when no product media' do
      variant_image = create(:media, viewable: product.default_variant)
      product.update_thumbnail!
      expect(product.reload.primary_media_id).to eq(variant_image.id)
    end
  end

  describe '#has_variant_images?' do
    let(:product) { create(:product) }

    context 'when no variants have images' do
      it 'returns false' do
        expect(product.has_variant_images?).to be false
      end
    end

    context 'when default variant has images' do
      let!(:image) { create(:media, viewable: product.default_variant) }

      it 'returns true' do
        expect(product.reload.has_variant_images?).to be true
      end
    end

    context 'when a variant has images' do
      let!(:variant) { create(:variant, product: product) }
      let!(:image) { create(:media, viewable: variant) }

      it 'returns true' do
        expect(product.reload.has_variant_images?).to be true
      end
    end

    context 'when variant_images are preloaded' do
      let!(:image) { create(:media, viewable: product.default_variant) }

      it 'uses loaded association' do
        loaded_product = Spree::Product.includes(:variant_images).find(product.id)

        expect(loaded_product.association(:variant_images)).to be_loaded
        expect(loaded_product.has_variant_images?).to be true
      end
    end

    context 'when variant_images are preloaded but empty' do
      it 'returns false' do
        loaded_product = Spree::Product.includes(:variant_images).find(product.id)

        expect(loaded_product.association(:variant_images)).to be_loaded
        expect(loaded_product.has_variant_images?).to be false
      end
    end
  end

  describe '#has_images?' do
    let(:product) { create(:product) }

    context 'when no variants have images' do
      it 'returns false' do
        expect(product.has_images?).to be false
      end
    end

    context 'when any variant has images' do
      let!(:variant) { create(:variant, product: product) }
      let!(:image) { create(:media, viewable: variant) }

      it 'returns true' do
        expect(product.reload.has_images?).to be true
      end
    end
  end

  describe '#media_count' do
    let(:product) { create(:product) }

    context 'when no variants have media' do
      it 'returns 0' do
        expect(product.media_count).to eq(0)
      end
    end

    context 'when default variant has media' do
      let!(:images) { create_list(:media, 2, viewable: product.default_variant) }

      it 'returns total media count' do
        expect(product.reload.media_count).to eq(2)
      end

      context 'when variant also has media' do
        let!(:variant) { create(:variant, product: product) }
        let!(:variant_images) { create_list(:media, 3, viewable: variant) }

        it 'returns total across all variants' do
          expect(product.reload.media_count).to eq(5)
        end
      end
    end

    context 'when only variant has media' do
      let!(:variant) { create(:variant, product: product) }
      let!(:variant_images) { create_list(:media, 3, viewable: variant) }

      it 'returns the variant media count' do
        expect(product.reload.media_count).to eq(3)
      end
    end
  end

  describe '#variant_for_images' do
    let(:product) { create(:product) }

    context 'when no variants have images' do
      it 'returns nil' do
        expect(product.variant_for_images).to be_nil
      end
    end

    context 'when the default variant has images' do
      let!(:image) { create(:media, viewable: product.default_variant) }

      it 'returns the default variant' do
        expect(product.reload.variant_for_images).to eq(product.default_variant)
      end
    end

    context 'when only a non-default variant has images' do
      let!(:variant2) { create(:variant, product: product) }
      let!(:image) { create(:media, viewable: variant2) }

      it 'returns the variant with images' do
        product.reload
        expect(product.default_variant.has_media?).to be false
        expect(product.variant_for_images).to eq(variant2)
      end
    end
  end

  describe '#secondary_image' do
    let(:product) { create(:product) }

    before { allow(Spree::Deprecation).to receive(:warn) }

    context 'when no variants have images' do
      it 'returns nil' do
        expect(product.secondary_image).to be_nil
        expect(Spree::Deprecation).to have_received(:warn).with(/Product#secondary_image is deprecated/)
      end
    end

    context 'when variant has only one image' do
      let!(:image) { create(:media, viewable: product.default_variant) }

      it 'returns nil' do
        expect(product.reload.secondary_image).to be_nil
      end
    end

    context 'when variant has multiple images' do
      let!(:image1) { create(:media, viewable: product.default_variant, position: 1) }
      let!(:image2) { create(:media, viewable: product.default_variant, position: 2) }

      it 'returns the second image' do
        expect(product.reload.secondary_image).to eq(image2)
      end
    end

    context 'when images are on a option variant' do
      let!(:variant) { create(:variant, product: product) }
      let!(:image1) { create(:media, viewable: variant, position: 1) }
      let!(:image2) { create(:media, viewable: variant, position: 2) }

      it 'returns the second image from that variant' do
        product.reload
        expect(product.secondary_image).to eq(image2)
      end
    end
  end

  describe 'image methods with eager loading' do
    let(:product) { create(:product) }
    let!(:variant) { create(:variant, product: product) }
    let!(:image) { create(:media, viewable: variant) }

    let(:storefront_includes) do
      [
        :prices,
        { variants: [:images, :prices, :option_values] }
      ]
    end

    it 'returns correct images with storefront includes' do
      loaded_product = Spree::Product.includes(*storefront_includes).find(product.id)

      expect(loaded_product.primary_media).to eq(image)
      expect(loaded_product.variant_for_images).to eq(variant)
      expect(loaded_product.has_images?).to be true
    end
  end

  describe 'default store assignment' do
    context 'no store passed' do
      let(:product) { create(:product, store: nil) }

      it 'auto-assigns the default store' do
        expect(product.store).to eq(Spree::Store.default)
      end
    end

    context 'store passed' do
      let(:product) { create(:product, store: store) }

      it 'uses the passed store' do
        expect(product.store).to eq(store)
      end
    end
  end

  describe '#category_ids=' do
    let(:product) { create(:product, store: store) }
    let(:category) { create(:category, store: store) }

    it 'assigns categories belonging to the product store' do
      product.update!(category_ids: [category.prefixed_id])
      expect(product.reload.categories).to include(category)
    end

    it 'ignores categories belonging to another store' do
      foreign_category = create(:category, store: create(:store))

      product.update!(category_ids: [category.prefixed_id, foreign_category.prefixed_id])

      expect(product.reload.categories).to include(category)
      expect(product.reload.categories).not_to include(foreign_category)
    end
  end

  describe '#collection_ids=' do
    let(:product) { create(:product, store: store) }
    let(:collection) { create(:collection, store: store) }

    it 'assigns collections belonging to the product store' do
      product.update!(collection_ids: [collection.prefixed_id])
      expect(product.reload.collections).to include(collection)
    end

    it 'keeps a collection picked, dropped and picked again before the first save' do
      product.collection_ids = [collection.prefixed_id]
      product.collection_ids = []
      product.collection_ids = [collection.prefixed_id]
      product.save!

      expect(product.reload.collections).to eq([collection])
    end

    it 'drops an unsaved pick that a later assignment leaves out' do
      product.collection_ids = [collection.prefixed_id]
      product.collection_ids = []
      product.save!

      expect(product.reload.collections).to be_empty
    end

    it 'keeps a collection that a later assignment picks again' do
      product.update!(collection_ids: [collection.prefixed_id])
      product.reload
      product.collection_ids = []
      product.collection_ids = [collection.prefixed_id]
      product.save!

      expect(product.reload.collections).to include(collection)
    end

    it 'ignores collections from another store' do
      foreign = create(:collection, store: create(:store))

      product.update!(collection_ids: [collection.prefixed_id, foreign.prefixed_id])

      expect(product.reload.collections).to include(collection)
      expect(product.reload.collections).not_to include(foreign)
    end

    # The list is the hand-picked set; rule memberships survive a write that
    # doesn't mention them.
    context 'with rule memberships' do
      let!(:automatic) { create(:automatic_collection, store: store) }

      before { create(:product_collection, :rule, collection: automatic, product: product) }

      it 'keeps a rule membership the payload leaves out' do
        product.update!(collection_ids: [collection.id])

        expect(product.reload.collections).to include(collection, automatic)
        expect(product.hand_picked_collection_ids).to eq([collection.id])
      end

      it 'makes a rule membership the payload names hand-picked' do
        product.update!(collection_ids: [automatic.id])

        expect(Spree::ProductCollection.find_by(collection: automatic, product: product).source).to eq('manual')
      end

      it 'drops hand-picks on an empty array and regenerates their collection' do
        product.update!(collection_ids: [collection.id])

        product.update!(collection_ids: [])

        expect(product.reload.collections).to eq([automatic])
      end

      it 'counts a pre-6.1 membership of a manual collection as hand-picked' do
        create(:product_collection, collection: collection, product: product).update_columns(source: nil)

        expect(product.reload.hand_picked_collection_ids).to eq([collection.id])

        product.update!(collection_ids: [])
        expect(product.reload.collections).to eq([automatic])
      end

      it 'lifts an exclusion when the product is hand-picked' do
        create(:collection_exclusion, collection: collection, product: product)

        product.update!(collection_ids: [collection.id])

        expect(collection.exclusions.reload).to be_empty
      end
    end
  end

  describe '#primary_category' do
    let(:product) { create(:product, store: store) }
    let(:category) { create(:category) }

    it 'returns the first assigned category' do
      product.update!(category_ids: [category.prefixed_id])
      # categories are read back as Spree::Category (scoped subclass), so match by id
      expect(product.reload.primary_category.id).to eq(category.id)
    end

    it 'is nil when the product has no categories' do
      expect(product.primary_category).to be_nil
    end
  end

  describe 'after_commit :auto_match_collections' do
    it 'is invoked on an eligible save' do
      create(:automatic_collection, store: store)

      expect { create(:product, store: store) }.
        to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob).at_least(:once)
    end
  end

  describe '#auto_match_collections' do
    let!(:product) { create(:product, store: store) }

    it 'enqueues AutoMatchCollectionsJob when the store has automatic collections' do
      create(:automatic_collection, store: store)

      expect { product.auto_match_collections }.
        to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob).with(product.id)
    end

    it 'does not enqueue when the store has no automatic collections' do
      expect { product.auto_match_collections }.
        not_to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob)
    end

    it 'only enqueues when a collection of the store has a rule that reads what changed' do
      create(:tag_collection_rule, collection: create(:automatic_collection, store: store), value: 'sale')

      expect { product.auto_match_collections(changed: [:prices]) }.
        not_to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob)
      expect { product.auto_match_collections(changed: [:tags]) }.
        to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob).with(product.id, ['tags'])
    end

    it 'names what a save changed' do
      create(:title_collection_rule, collection: create(:automatic_collection, store: store), value: 'Mug')

      expect { product.update!(name: 'Mug') }.to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob).with(product.id, ['name'])
      expect { product.update!(meta_title: 'Mug') }.not_to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob)
    end

    it 'is enqueued for an archived product, whose rule memberships the job removes' do
      create(:automatic_collection, store: store)

      expect { product.update!(status: 'archived') }.to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob).with(product.id)
    end

    it 'enqueues once while a job is pending' do
      create(:automatic_collection, store: store)
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)

      expect { 2.times { product.auto_match_collections } }.
        to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob).exactly(:once)
    end

    it 'is enqueued when a price changes and a collection uses a price rule' do
      create(:price_collection_rule, collection: create(:automatic_collection, store: store))

      expect { Spree::Price.find_by(variant: product.default_variant, currency: 'USD').update!(amount: 77) }.
        to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob).with(product.id, ['prices'])
    end

    it 'still enqueues when the cache is unreachable' do
      create(:automatic_collection, store: store)
      allow(Rails.cache).to receive(:read).and_return(nil)
      allow(Rails.cache).to receive(:write).and_return(nil)

      expect { product.auto_match_collections }.to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob)
    end

    it 'is enqueued when an allocation takes the last unit' do
      create(:in_stock_collection_rule, collection: create(:automatic_collection, store: store))
      level = product.default_variant.stock_levels.first
      level.update_columns(count_on_hand: 1, allocated_count: 0, backorderable: false)

      expect { level.reload.adjust_allocated_count(1) }.
        to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob).with(product.id, ['stock'])
    end

    it 'is not enqueued when stock moves without crossing zero' do
      create(:in_stock_collection_rule, collection: create(:automatic_collection, store: store))
      level = product.default_variant.stock_levels.first
      level.update_columns(count_on_hand: 10, allocated_count: 0)

      expect { level.reload.update!(count_on_hand: 9) }.not_to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob)
    end

    it 'is enqueued when stock changes and a collection uses an in-stock rule' do
      create(:in_stock_collection_rule, collection: create(:automatic_collection, store: store))

      level = product.default_variant.stock_levels.first
      level.update_columns(count_on_hand: 0, allocated_count: 0, backorderable: false)

      expect { level.reload.update!(count_on_hand: 7) }.
        to have_enqueued_job(Spree::Products::AutoMatchCollectionsJob).with(product.id, ['stock'])
    end
  end

  describe '#any_variant_in_stock_or_backorderable?' do
    subject { product.any_variant_in_stock_or_backorderable? }

    let!(:product) { create(:product) }
    let(:stock_level) { variant.stock_levels.first }

    context 'when only default variant is in stock or backorderable' do
      it { expect(subject).to eq(true) }
    end

    context 'with more variants aside from the default variant' do
      # makes the stock items available for the before hook
      let!(:variant) { create(:variant, product: product) }

      before do
        Spree::StockLevel.update_all(backorderable: false)
        product.reload
      end

      context 'with at least one option variant stock items count_on_hand > 0' do
        before do
          # make all stock items in stock, also for the default variant
          Spree::StockLevel.all.each { |stock_level| stock_level.set_count_on_hand(1) }
        end

        it { expect(subject).to eq(true) }
      end

      context 'when all option variant stock items have count_on_hand <= 0' do
        before { stock_level.set_count_on_hand(0) }

        it { expect(subject).to eq(false) }

        context 'when all option variant stock items have track_inventory = false' do
          before { variant.update(track_inventory: false) }

          it { expect(subject).to be(true) }
        end

        context 'when all option variant stock items have backorderable = true' do
          before { stock_level.update(backorderable: true) }

          it { expect(subject).to eq(true) }
        end
      end
    end

    context 'when the only stocked variant is discontinued' do
      let!(:variant) { create(:variant, product: product) }

      before do
        Spree::StockLevel.update_all(backorderable: false)
        product.default_variant.stock_levels.first.set_count_on_hand(0)
        variant.stock_levels.first.set_count_on_hand(10)
        variant.update_column(:discontinue_on, 1.day.ago)
        product.reload
      end

      it { expect(subject).to eq(false) }
    end
  end

  describe '#to_csv' do
    let(:store) { Spree::Store.default }
    let(:product) { create(:product) }
    let(:category) { create(:category, name: 'My Taxon') }

    before do
      product.categories << category
    end

    context 'when product has no variants' do
      it 'returns an array with one line of CSV data' do
        csv_lines = product.to_csv(store)
        expect(csv_lines.size).to eq(1)

        csv_line = csv_lines.first
        expect(csv_line).to include(product.name)
        expect(csv_line).to include(product.default_variant.sku)
      end
    end

    context 'when product has variants' do
      let!(:variant1) { create(:variant, product: product) }
      let!(:variant2) { create(:variant, product: product) }

      before do
        product.default_variant.update!(sku: 'test-product-default-sku')
      end

      it 'returns an array with CSV data for each variant including the default variant' do
        csv_lines = product.reload.to_csv(store)
        expect(csv_lines.size).to eq(3)

        expect(csv_lines[0]).to include(product.name)
        expect(csv_lines[0]).to include('test-product-default-sku')

        expect(csv_lines[1]).not_to include(product.name)
        expect(csv_lines[1]).to include(variant1.sku)

        expect(csv_lines[2]).not_to include(product.name)
        expect(csv_lines[2]).to include(variant2.sku)
      end
    end

    context 'when store is not provided' do
      it "uses the product's own store" do
        expect(product.to_csv).to be_present
      end
    end

    context 'when store has multiple currencies' do
      let!(:variant1) { create(:variant, product: product) }

      before do
        variant1.set_price('EUR', 52.99, 62.99)
        product.default_variant.set_price('EUR', 10.99)
        allow(store).to receive(:supported_currencies_list).and_return(
          [Money::Currency.find('USD'), Money::Currency.find('EUR')]
        )
      end

      it 'appends price-only rows for additional currencies' do
        csv_lines = product.reload.to_csv(store)

        # 2 default currency rows (default variant + variant) + 2 EUR price-only rows
        expect(csv_lines.size).to eq(4)

        # First 2 rows are normal USD rows
        expect(csv_lines[0]).to include(product.name)
        expect(csv_lines[1]).to include(variant1.sku)

        # Last 2 rows are EUR price-only rows
        eur_default_variant = csv_lines[2]
        eur_variant = csv_lines[3]

        slug_idx = Spree::CSV::ProductVariantPresenter::CSV_HEADERS.index('slug')
        sku_idx = Spree::CSV::ProductVariantPresenter::CSV_HEADERS.index('sku')
        price_idx = Spree::CSV::ProductVariantPresenter::CSV_HEADERS.index('price')
        compare_idx = Spree::CSV::ProductVariantPresenter::CSV_HEADERS.index('compare_at_price')
        currency_idx = Spree::CSV::ProductVariantPresenter::CSV_HEADERS.index('currency')
        name_idx = Spree::CSV::ProductVariantPresenter::CSV_HEADERS.index('name')

        expect(eur_default_variant[slug_idx]).to eq product.slug
        expect(eur_default_variant[sku_idx]).to eq product.default_variant.sku
        expect(eur_default_variant[price_idx]).to eq '10.99'
        expect(eur_default_variant[currency_idx]).to eq 'EUR'
        expect(eur_default_variant[name_idx]).to be_nil

        expect(eur_variant[slug_idx]).to eq product.slug
        expect(eur_variant[sku_idx]).to eq variant1.sku
        expect(eur_variant[price_idx]).to eq '52.99'
        expect(eur_variant[compare_idx]).to eq '62.99'
        expect(eur_variant[currency_idx]).to eq 'EUR'
        expect(eur_variant[name_idx]).to be_nil
      end

      it 'skips variants without a price in the additional currency' do
        # variant1 has EUR price (from before block), default variant has EUR price too
        # We verify that only variants with EUR prices get EUR rows
        csv_lines = product.reload.to_csv(store)

        eur_lines = csv_lines.select { |row| row[Spree::CSV::ProductVariantPresenter::CSV_HEADERS.index('currency')] == 'EUR' }
        usd_lines = csv_lines.select { |row| row[Spree::CSV::ProductVariantPresenter::CSV_HEADERS.index('currency')] == 'USD' }

        expect(usd_lines.size).to eq(2) # default variant + variant1
        expect(eur_lines.size).to eq(2) # default variant + variant1 (both have EUR prices)

        # Now remove the EUR price from default variant
        product.default_variant.prices.base_prices.find_by(currency: 'EUR')&.destroy

        csv_lines = product.reload.to_csv(store)
        eur_lines = csv_lines.select { |row| row[Spree::CSV::ProductVariantPresenter::CSV_HEADERS.index('currency')] == 'EUR' }

        expect(eur_lines.size).to eq(1) # only variant1
        expect(eur_lines[0][Spree::CSV::ProductVariantPresenter::CSV_HEADERS.index('sku')]).to eq variant1.sku
      end
    end

    context 'when stock sits at several locations' do
      let(:headers) { Spree::CSV::ProductVariantPresenter::CSV_HEADERS }
      let(:variant) { product.default_variant }
      let(:seller) { create(:seller, store: store) }
      let(:warehouse) { create(:stock_location, store: store, name: 'Warehouse B') }
      let(:empty_location) { create(:stock_location, store: store, name: 'Empty') }
      let(:seller_location) { create(:stock_location, store: store, seller: seller, name: 'Seller Shed') }

      before do
        variant.update!(sku: 'MUG', track_inventory: true)
        variant.set_stock(12, false, store.default_stock_location)
        variant.set_stock(5, true, warehouse)
        variant.set_stock(0, false, empty_location)
        variant.set_stock(7, false, seller_location)
      end

      def stock_rows(lines)
        lines.map { |row| row.values_at(headers.index('inventory_count'), headers.index('stock_location')) }
      end

      it "covers the marketplace's locations, the default on the full row" do
        expect(stock_rows(product.reload.to_csv(store))).to eq [[12, nil], [5, 'Warehouse B']]
      end

      it "also covers the seller's own locations for a seller's product" do
        product.update!(seller: seller)

        expect(stock_rows(product.reload.to_csv(store))).to eq [[12, nil], [5, 'Warehouse B'], [7, 'Seller Shed']]
      end

      it "covers only a seller's own locations on the seller's export" do
        expect(stock_rows(product.reload.to_csv(store, seller: seller, default_stock_location: seller_location))).to eq [[7, nil]]
      end
    end
  end

  describe '#to_translation_csv' do
    let(:store) { Spree::Store.default }
    let!(:product) { create(:product) }

    before do
      Mobility.with_locale(:de) do
        product.update!(name: 'Jeanshemd', description: 'Ein Hemd.')
      end
      Mobility.with_locale(:fr) do
        product.update!(name: 'Chemise en Jean')
      end
    end

    it 'returns translation rows for specified locales' do
      rows = product.to_translation_csv(store, %w[de fr])
      expect(rows.size).to eq 2

      de_row = rows.find { |r| r[1] == 'de' }
      expect(de_row[0]).to eq product.slug
      expect(de_row[2]).to eq 'Jeanshemd'
      expect(de_row[3]).to eq 'Ein Hemd.'

      fr_row = rows.find { |r| r[1] == 'fr' }
      expect(fr_row[2]).to eq 'Chemise en Jean'
    end

    it 'skips locales without any translations' do
      rows = product.to_translation_csv(store, %w[de es])
      expect(rows.size).to eq 1
      expect(rows[0][1]).to eq 'de'
    end
  end

  describe '#on_sale?' do
    subject { product.on_sale?(currency) }

    let(:product) { create(:product) }
    let(:currency) { 'EUR' }
    let(:variant_1) { create(:variant, product: product) }
    let(:variant_2) { create(:variant, product: product) }

    context 'when at least one variant is on sale' do
      let!(:eur_price_1) { create(:price, variant: variant_1, currency: 'EUR', compare_at_amount: 200.00) }

      it 'returns true' do
        expect(subject).to be true
      end
    end

    context 'when no variant is on sale' do
      it 'returns false' do
        expect(subject).to be false
      end
    end
  end

  describe '#first_or_default_variant' do
    subject { product.first_or_default_variant('USD') }

    let!(:product) { create(:product) }

    context 'without variants' do
      it 'returns the default variant' do
        expect(subject).to eq(product.default_variant)
      end
    end

    context 'with a variant in the given currency' do
      let!(:variant_1) { create(:variant, product: product) }
      let!(:variant_2) { create(:variant, product: product) }

      before do
        product.reload.prices.where(currency: 'USD').delete_all

        create(:price, variant: variant_1, currency: 'PLN', amount: 10)
        create(:price, variant: variant_2, currency: 'USD', amount: 10)
      end

      it 'returns the available variant in the given currency' do
        expect(subject).to eq(variant_2)
      end
    end

    context 'with all variants in different currencies' do
      let!(:variant_1) { create(:variant, product: product) }
      let!(:variant_2) { create(:variant, product: product) }

      before do
        product.reload.prices.where(currency: 'USD').delete_all

        create(:price, variant: variant_1, currency: 'PLN', amount: 10)
        create(:price, variant: variant_2, currency: 'GBP', amount: 10)
      end

      it 'returns the first variant' do
        expect(subject).to eq(product.variants.first)
      end
    end
  end

  describe '#first_available_variant' do
    subject { product.first_available_variant('USD') }

    let!(:product) { create(:product) }

    let!(:variant_1) { create(:variant, product: product, create_stock: false) }
    let!(:variant_2) { create(:variant, product: product) }
    let!(:variant_3) { create(:variant, product: product) }
    let!(:variant_4) { create(:variant, product: product) }
    let!(:variant_5) { create(:variant, product: product) }

    before do
      product.reload.prices.where(currency: 'USD').delete_all

      create(:price, variant: variant_2, currency: 'PLN', amount: 10)
      create(:price, variant: variant_4, currency: 'USD', amount: 20)
      create(:price, variant: variant_5, currency: 'USD', amount: 10)
    end

    it 'returns the first available variant' do
      expect(subject).to eq(variant_4)
    end
  end

  describe '#price_varies?' do
    subject { product.price_varies?('USD') }

    let!(:product) { create(:product) }

    let!(:variant_1) { create(:variant, product: product) }
    let!(:variant_2) { create(:variant, product: product) }

    before do
      product.reload.prices.where(currency: 'USD').delete_all
    end

    context 'when all variants have the same price in the given currency' do
      before do
        create(:price, variant: variant_1, currency: 'USD', amount: 10)
        create(:price, variant: variant_1, currency: 'PLN', amount: 15)

        create(:price, variant: variant_2, currency: 'USD', amount: 10)
        create(:price, variant: variant_2, currency: 'PL', amount: 20)
      end

      it { is_expected.to be(false) }
    end

    context 'when variants have different prices in the given currency' do
      before do
        create(:price, variant: variant_1, currency: 'USD', amount: 10)
        create(:price, variant: variant_2, currency: 'USD', amount: 20)
      end

      it { is_expected.to be(true) }
    end

    # A price list's rows are what one audience pays under an agreement, and a
    # ladder holds several rows for one variant — neither makes the shop price
    # vary (docs/plans/6.0-volume-pricing.md).
    context 'when a price list prices the variants differently' do
      let(:price_list) { create(:price_list, :active) }

      before do
        create(:price, variant: variant_1, currency: 'USD', amount: 10)
        create(:price, variant: variant_2, currency: 'USD', amount: 10)
        create(:price, variant: variant_1, currency: 'USD', amount: 7, price_list: price_list)
        create(:price, variant: variant_1, currency: 'USD', amount: 5, price_list: price_list, min_quantity: 24)
      end

      it { is_expected.to be(false) }
    end
  end

  describe '#any_variant_available?' do
    subject { product.any_variant_available?('USD') }

    let!(:product) { create(:product) }

    context 'without variants' do
      before do
        product.default_variant.prices.where(currency: 'USD').delete_all
        product.default_variant.prices.create(currency: currency, amount: 10)
      end

      context 'when default variant is available' do
        let(:currency) { 'USD' }

        it { is_expected.to be(true) }
      end

      context 'when default variant is not available' do
        let(:currency) { 'PLN' }

        it { is_expected.to be(false) }
      end
    end

    context 'with variants' do
      let!(:variant_1) { create(:variant, product: product) }
      let!(:variant_2) { create(:variant, product: product) }

      before do
        product.reload.prices.where(currency: 'USD').delete_all

        create(:price, variant: variant_1, currency: 'PLN', amount: 10)
        create(:price, variant: variant_2, currency: currency, amount: 10)
      end

      context 'when all variants are available' do
        let(:currency) { 'USD' }

        it { is_expected.to be(true) }
      end

      context 'when no variants are available' do
        let(:currency) { 'PLN' }

        it { is_expected.to be(false) }
      end
    end
  end

  describe '#lowest_price' do
    subject { product.lowest_price('USD') }

    let!(:product) { create(:product) }

    let!(:variant_1) { create(:variant, product: product) }
    let!(:variant_2) { create(:variant, product: product) }
    let!(:variant_3) { create(:variant, product: product) }

    let(:price_1) { create(:price, variant: variant_1, currency: 'PLN', amount: 10) }
    let(:price_2) { create(:price, variant: variant_2, currency: 'USD', amount: 20) }
    let(:price_3) { create(:price, variant: variant_3, currency: 'USD', amount: 18) }

    before do
      product.reload.prices.where(currency: 'USD').delete_all

      price_1
      price_2
      price_3
    end

    it 'returns the lowest price' do
      expect(subject).to eq(price_3)
    end

    # Quoting a contract price as the product's "from" price would show every
    # shopper an agreement they are not party to.
    it 'ignores a price list\'s rows, including its quantity breaks' do
      list = create(:price_list, :active)
      create(:price, variant: variant_2, currency: 'USD', amount: 9, price_list: list)
      create(:price, variant: variant_2, currency: 'USD', amount: 3, price_list: list, min_quantity: 24)

      expect(subject).to eq(price_3)
    end
  end

  describe 'scopes' do
    describe '.not_discontinued' do
      let(:product) { create(:product) }
      let(:discontinued_product) { create(:product, unpublished_at: Time.current - 1.day) }

      context 'when nothing is passed as an argument' do
        it 'returns only not discontinued products' do
          products = Spree::Product.not_discontinued
          expect(products).to include(product)
          expect(products).not_to include(discontinued_product)
        end
      end

      context 'when false is passed as an argument' do
        it 'returns all products' do
          products = Spree::Product.not_discontinued(false)

          expect(products).to include(product,discontinued_product)
        end
      end
    end

    describe '.available' do
      let!(:discontinued_product) { create(:product, unpublished_at: 1.day.ago) }
      let!(:future_product) { create(:product, published_at: 1.day.from_now, status: 'active') }
      let!(:active_product) { create(:product, published_at: 1.day.ago, status: 'active') }

      before do
        active_product.default_variant.set_price('USD', 10)
        future_product.default_variant.set_price('USD', 10)
        discontinued_product.default_variant.set_price('USD', 10)
      end

      context 'when available_on is specified' do
        subject(:available_products) { described_class.available(Time.current) }

        let!(:draft_product) { create(:product, published_at: 1.day.ago, status: 'draft') }

        before do
          draft_product.default_variant.set_price('USD', 10)
        end

        it 'returns products available before or on the specified date' do
          expect(available_products).to contain_exactly(active_product)
        end

        it 'excludes draft products even if available_on is in the past' do
          expect(available_products).not_to include(draft_product)
        end
      end

      context 'when available_on is not specified' do
        subject(:available_products) { described_class.available }

        it 'returns active, not discontinued products' do
          expect(available_products).to contain_exactly(active_product, future_product)
        end
      end

      context 'when show_products_without_price is false' do
        subject(:available_products) { described_class.available(nil, 'USD') }

        before do
          stub_store_preferences(show_products_without_price: false)
        end

        let!(:active_product_2) { create(:product, status: 'active') }
        let!(:active_product_3) { create(:product, status: 'active') }
        let!(:active_product_4) { create(:product, status: 'active') }

        before do
          active_product_2.default_variant.set_price('USD', 10)
          # Remove USD price and set only PLN for active_product_3
          active_product_3.default_variant.prices.delete_all
          active_product_3.default_variant.set_price('PLN', 10)
          # Remove USD price from active_product_4 (no price at all)
          active_product_4.default_variant.prices.delete_all
        end

        it 'only returns products with prices in the specified currency' do
          expect(available_products).to contain_exactly(future_product, active_product, active_product_2)
        end
      end

      context 'when show_products_without_price is true' do
        subject(:available_products) { described_class.available(nil, 'USD') }

        before do
          stub_store_preferences(show_products_without_price: true)
        end

        let!(:active_product_2) { create(:product, status: 'active') }
        let!(:active_product_3) { create(:product, status: 'active') }
        let!(:active_product_4) { create(:product, status: 'active') }

        before do
          active_product_2.default_variant.set_price('USD', 10)
          # Remove USD price and set only PLN for active_product_3
          active_product_3.default_variant.prices.delete_all
          active_product_3.default_variant.set_price('PLN', 10)
          # Remove USD price from active_product_4 (no price at all)
          active_product_4.default_variant.prices.delete_all
        end

        it 'returns products regardless of price' do
          expect(available_products).to contain_exactly(
            future_product, active_product, active_product_2, active_product_3, active_product_4
          )
        end
      end
    end

    describe '.ransackable_attributes and .ransackable_scopes while prices are hidden' do
      before { Spree::Current.prices_hidden = true }

      it 'leaves price filters and sorts out for shoppers' do
        expect(described_class.ransackable_attributes(:store)).not_to include('price')
        expect(described_class.ransackable_scopes(:store)).not_to include('price_gte', 'price_between', 'ascend_by_price')
      end

      it 'keeps them for staff' do
        expect(described_class.ransackable_attributes).to include('price')
        expect(described_class.ransackable_scopes).to include('price_gte', 'price_between', 'ascend_by_price')
      end
    end

    describe '.ascend_by_price' do
      let!(:product_cheap) { create(:product, name: 'Cheap Product') }
      let!(:product_mid) { create(:product, name: 'Mid Product') }
      let!(:product_expensive) { create(:product, name: 'Expensive Product') }
      let!(:product_no_price) { create(:product, name: 'No Price Product') }

      before do
        product_cheap.default_variant.prices.delete_all
        product_mid.default_variant.prices.delete_all
        product_expensive.default_variant.prices.delete_all
        product_no_price.default_variant.prices.delete_all

        create(:price, variant: product_cheap.default_variant, amount: 10.00)
        create(:price, variant: product_mid.default_variant, amount: 50.00)
        create(:price, variant: product_expensive.default_variant, amount: 100.00)
      end

      it 'orders products by minimum price ascending' do
        products = described_class.where(id: [product_cheap.id, product_mid.id, product_expensive.id]).ascend_by_price
        expect(products.map(&:name)).to eq(['Cheap Product', 'Mid Product', 'Expensive Product'])
      end

      it 'places products without prices at the end' do
        products = described_class.where(id: [product_cheap.id, product_no_price.id]).ascend_by_price
        expect(products.map(&:name)).to eq(['Cheap Product', 'No Price Product'])
      end

      it 'reads only listing prices in the current currency' do
        create(:price, variant: product_expensive.default_variant, amount: 1.00, currency: 'EUR')
        create(:price, variant: product_expensive.default_variant, amount: 2.00, price_list: create(:price_list))

        products = described_class.where(id: [product_cheap.id, product_expensive.id]).ascend_by_price
        expect(products.map(&:name)).to eq(['Cheap Product', 'Expensive Product'])
      end

      context 'with variant prices' do
        let!(:product_with_variants) { create(:product, name: 'Variant Product') }
        let!(:variant1) { create(:variant, product: product_with_variants) }
        let!(:variant2) { create(:variant, product: product_with_variants) }

        before do
          product_with_variants.default_variant.prices.delete_all
          variant1.prices.delete_all
          variant2.prices.delete_all

          # Variant prices only (no default variant price)
          create(:price, variant: variant1, amount: 5.00)
          create(:price, variant: variant2, amount: 15.00)
        end

        it 'uses minimum variant price for sorting' do
          products = described_class.where(id: [product_cheap.id, product_with_variants.id]).ascend_by_price
          # product_with_variants has min price 5.00, product_cheap has 10.00
          expect(products.map(&:name)).to eq(['Variant Product', 'Cheap Product'])
        end
      end
    end

    describe '.descend_by_price' do
      let!(:product_cheap) { create(:product, name: 'Cheap Product') }
      let!(:product_mid) { create(:product, name: 'Mid Product') }
      let!(:product_expensive) { create(:product, name: 'Expensive Product') }
      let!(:product_no_price) { create(:product, name: 'No Price Product') }

      before do
        product_cheap.default_variant.prices.delete_all
        product_mid.default_variant.prices.delete_all
        product_expensive.default_variant.prices.delete_all
        product_no_price.default_variant.prices.delete_all

        create(:price, variant: product_cheap.default_variant, amount: 10.00)
        create(:price, variant: product_mid.default_variant, amount: 50.00)
        create(:price, variant: product_expensive.default_variant, amount: 100.00)
      end

      it 'orders products by maximum price descending' do
        products = described_class.where(id: [product_cheap.id, product_mid.id, product_expensive.id]).descend_by_price
        expect(products.map(&:name)).to eq(['Expensive Product', 'Mid Product', 'Cheap Product'])
      end

      it 'places products without prices at the end' do
        products = described_class.where(id: [product_expensive.id, product_no_price.id]).descend_by_price
        expect(products.map(&:name)).to eq(['Expensive Product', 'No Price Product'])
      end

      it 'reads only listing prices in the current currency' do
        create(:price, variant: product_cheap.default_variant, amount: 1000.00, currency: 'EUR')
        create(:price, variant: product_cheap.default_variant, amount: 900.00, price_list: create(:price_list))

        products = described_class.where(id: [product_cheap.id, product_expensive.id]).descend_by_price
        expect(products.map(&:name)).to eq(['Expensive Product', 'Cheap Product'])
      end

      context 'with variant prices' do
        let!(:product_with_variants) { create(:product, name: 'Variant Product') }
        let!(:variant1) { create(:variant, product: product_with_variants) }
        let!(:variant2) { create(:variant, product: product_with_variants) }

        before do
          product_with_variants.default_variant.prices.delete_all
          variant1.prices.delete_all
          variant2.prices.delete_all

          # Variant prices only (no default variant price)
          create(:price, variant: variant1, amount: 200.00)
          create(:price, variant: variant2, amount: 150.00)
        end

        it 'uses maximum variant price for sorting' do
          products = described_class.where(id: [product_expensive.id, product_with_variants.id]).descend_by_price
          # product_with_variants has max price 200.00, product_expensive has 100.00
          expect(products.map(&:name)).to eq(['Variant Product', 'Expensive Product'])
        end
      end
    end
  end

  describe 'status' do
    it 'rejects an unknown status' do
      expect(build(:product, status: 'nonsense')).not_to be_valid
    end

    # has_status must not shadow this one: Product.active takes a currency and
    # joins prices, where a plain status lookup would silently return a
    # different set.
    it 'keeps the currency-aware active scope' do
      expect(described_class.active(nil).to_sql).to include(Spree::Price.table_name)
    end
  end

  describe '#has_variants?' do
    let(:product) { create(:product) }

    context 'a simple product (only the default variant)' do
      it 'returns false' do
        expect(product.has_variants?).to be false
      end

      it 'has variant_count of 1' do
        expect(product.reload.variant_count).to eq 1
      end
    end

    context 'with additional variants' do
      before { create(:variant, product: product) }

      it 'returns true' do
        expect(product.reload.has_variants?).to be true
      end

      it 'has variant_count of 2' do
        expect(product.reload.variant_count).to eq 2
      end
    end

    context 'when variants are loaded in memory' do
      let(:product) { create(:product) }

      before do
        create(:variant, product: product)
        product.reload
        product.variants.load
      end

      it 'uses the loaded association instead of variant_count' do
        expect(product.has_variants?).to be true
      end
    end
  end

  describe '#tags=' do
    let(:product) { create(:product) }

    it 'sets tag_list from array' do
      product.tags = ['eco', 'sale']
      product.save!
      expect(product.reload.tag_list).to match_array(['eco', 'sale'])
    end

    it 'clears tags with empty array' do
      product.update!(tag_list: ['old'])
      product.tags = []
      product.save!
      expect(product.reload.tag_list).to be_empty
    end
  end

  describe 'nested variants' do
    let(:product) { create(:product) }

    context 'with hash params' do
      it 'creates new variants' do
        Spree.product_update_workflow.call(product: product, attributes: { variants: [
          { sku: 'V1', prices: [{ amount: 10, currency: 'USD' }], options: [{ name: 'Size', value: 'S' }] },
          { sku: 'V2', prices: [{ amount: 20, currency: 'USD' }], options: [{ name: 'Size', value: 'M' }] }
        ] })

        expect(product.variants.count).to eq(2)
        expect(product.variants.pluck(:sku)).to match_array(%w[V1 V2])
      end

      it 'updates existing variants by prefixed id' do
        variant = create(:variant, product: product)
        Spree.product_update_workflow.call(product: product, attributes: { variants: [{ id: variant.prefixed_id, sku: 'UPDATED' }] })

        expect(variant.reload.sku).to eq('UPDATED')
      end

      it 'removes unlisted variants' do
        v1 = create(:variant, product: product)
        v2 = create(:variant, product: product)

        Spree.product_update_workflow.call(product: product, attributes: { variants: [{ id: v1.prefixed_id, sku: v1.sku }] })

        expect(product.variants.reload).to include(v1)
        expect(product.variants).not_to include(v2)
      end
    end

    context 'with Variant objects' do
      it 'passes through to ActiveRecord setter' do
        variant = build(:variant)
        product.variants = [variant]
        expect(product.variants).to include(variant)
      end
    end

    # Guards the POST /products response: derived state the serializer reads
    # (variant_count, default_variant, price) must reflect the deferred
    # variant creation WITHOUT a reload, since the controller serializes the
    # same in-memory product it just saved.
    context 'in-memory derived state after build + save (no reload)' do
      it 'reflects new option-bearing variants in variant_count and default_variant' do
        new_product = Spree.product_create_workflow.call(
          store: store,
          attributes: {
            name: 'Fresh Variants',
            variants: [
              { sku: 'FV-1', prices: [{ amount: 10, currency: 'USD' }], options: [{ name: 'Size', value: 'S' }] },
              { sku: 'FV-2', prices: [{ amount: 20, currency: 'USD' }], options: [{ name: 'Size', value: 'M' }] }
            ]
          }
        ).value

        expect(new_product.variant_count).to eq(2)
        expect(new_product.default_variant.sku).to eq('FV-1')
        expect(new_product.price_in('USD').amount).to be_present
      end

      it 'reflects an options-less default variant in default_variant and price' do
        new_product = Spree.product_create_workflow.call(
          store: store,
          attributes: { name: 'Fresh Simple', variants: [{ sku: 'FS-1', prices: [{ amount: 15, currency: 'USD' }], options: [] }] }
        ).value

        expect(new_product.variant_count).to eq(1)
        expect(new_product.default_variant.sku).to eq('FS-1')
        expect(new_product.price_in('USD').amount).to eq(15)
      end
    end
  end

  describe 'nested media' do
    let(:product) { create(:product) }
    let(:fixture_path) { File.expand_path('../../fixtures/thinking-cat.jpg', __dir__) }
    let(:blob) do
      ActiveStorage::Blob.create_and_upload!(
        io: File.open(fixture_path),
        filename: 'cat.jpg',
        content_type: 'image/jpeg'
      )
    end

    context 'on a persisted record' do
      it 'attaches a new media item from a signed_id' do
        expect {
          Spree.product_update_workflow.call(product: product, attributes: { media: [{ signed_id: blob.signed_id, alt: 'A cat', position: 1 }] })
        }.to change(product.media, :count).by(1)

        image = product.media.find_by(alt: 'A cat')
        expect(image).to be_present
        expect(image.attachment).to be_attached
        expect(image.media_type).to eq('image')
        expect(image.position).to eq(1)
      end

      it 'patches an existing media item by id (alt, position)' do
        existing = product.media.build(alt: 'Old', position: 1)
        existing.attachment.attach(io: File.open(fixture_path), filename: 'cat.jpg', content_type: 'image/jpeg')
        existing.save!

        Spree.product_update_workflow.call(product: product, attributes: { media: [{ id: existing.prefixed_id, alt: 'New alt', position: 5 }] })

        expect(existing.reload.alt).to eq('New alt')
        expect(existing.position).to eq(5)
      end

      it 'patches variant_ids on an existing media item' do
        existing = product.media.build(alt: 'Photo', position: 1)
        existing.attachment.attach(io: File.open(fixture_path), filename: 'cat.jpg', content_type: 'image/jpeg')
        existing.save!

        variant = create(:variant, product: product)
        product.reload # refresh the variants cache so the out-of-band variant resolves

        Spree.product_update_workflow.call(product: product, attributes: { media: [{ id: existing.prefixed_id, variant_ids: [variant.id] }] })

        expect(existing.reload.variants).to include(variant)
      end

      it 'rejects an unknown media type' do
        expect {
          Spree.product_update_workflow.call(product: product, attributes: { media: [{ signed_id: blob.signed_id, media_type: 'audio' }] })
        }.to raise_error(ActiveRecord::RecordInvalid)
      end

      it 'adds an external video without a file' do
        expect {
          Spree.product_update_workflow.call(product: product, attributes: { media: [
            { media_type: 'external_video', external_video_url: 'https://vimeo.com/123456789', position: 1 }
          ] })
        }.to change(product.media, :count).by(1)

        video = product.media.find_by(media_type: 'external_video')
        expect(video.attachment).not_to be_attached
        expect(video.external_video.provider).to eq('vimeo')
      end

      it 'rejects an external video Spree cannot embed' do
        expect {
          Spree.product_update_workflow.call(product: product, attributes: { media: [
            { media_type: 'external_video', external_video_url: 'https://example.com/clip.mp4' }
          ] })
        }.to raise_error(ActiveRecord::RecordInvalid)
      end

      it 'attaches a poster to a video through the inline path' do
        poster = ActiveStorage::Blob.create_and_upload!(
          io: File.open(fixture_path), filename: 'poster.jpg', content_type: 'image/jpeg'
        )

        Spree.product_update_workflow.call(product: product, attributes: { media: [
          {
            media_type: 'external_video',
            external_video_url: 'https://vimeo.com/123456789',
            poster_signed_id: poster.signed_id
          }
        ] })

        video = product.media.find_by(media_type: 'external_video')
        expect(video.poster).to be_attached
        expect(video.still_image).to eq(video.poster)
      end

      it 'patches the focal point on an existing media item' do
        existing = product.media.build(alt: 'Photo', position: 1)
        existing.attachment.attach(io: File.open(fixture_path), filename: 'cat.jpg', content_type: 'image/jpeg')
        existing.save!

        Spree.product_update_workflow.call(product: product, attributes: { media: [{ id: existing.prefixed_id, focal_point_x: 0.25, focal_point_y: 0.75 }] })

        expect(existing.reload.focal_point).to eq({ x: 0.25, y: 0.75 })
      end

      it 'silently skips entries with neither id nor signed_id' do
        expect {
          Spree.product_update_workflow.call(product: product, attributes: { media: [{ alt: 'nothing-to-attach' }] })
        }.not_to change(product.media, :count)
      end

      it 'silently skips id entries that do not match an existing media item' do
        expect {
          Spree.product_update_workflow.call(product: product, attributes: { media: [{ id: 'asset_doesnotexist', alt: 'ignored' }] })
        }.not_to change(product.media, :count)
      end

      it 'preserves an existing media item omitted from the array (no implicit delete)' do
        existing = product.media.build(alt: 'Keep me', position: 1, type: 'Spree::Media')
        existing.attachment.attach(io: File.open(fixture_path), filename: 'cat.jpg', content_type: 'image/jpeg')
        existing.save!

        expect {
          Spree.product_update_workflow.call(product: product, attributes: { media: [{ signed_id: blob.signed_id, alt: 'New entry', position: 2 }] })
        }.to change(product.media, :count).by(1)

        expect(product.media.find_by(id: existing.id)).to be_present
      end
    end

    context 'on a new record' do
      it 'defers attachment until after the product is saved' do
        new_product = nil

        expect {
          new_product = Spree.product_create_workflow.call(
            store: store,
            attributes: { name: 'Deferred Media', media: [{ signed_id: blob.signed_id, alt: 'Pending', position: 1 }] }
          ).value
        }.to change(Spree::Media, :count).by(1)

        image = new_product.media.find_by(alt: 'Pending')
        expect(image).to be_present
        expect(image.attachment).to be_attached
      end
    end

    context 'with media model instances' do
      it 'passes through to ActiveRecord setter' do
        image = build(:media)
        image.attachment.attach(io: File.open(fixture_path), filename: 'cat.jpg', content_type: 'image/jpeg')

        product.media = [image]
        expect(product.media).to include(image)
      end
    end

    context 'with a blank array' do
      it 'is a no-op' do
        expect {
          product.media = []
        }.not_to change(product.media, :count)
      end
    end
  end

  describe 'assign_default_tax_category with explicit tax_category_id' do
    let!(:default_tc) { create(:tax_category, is_default: true) }
    let!(:custom_tc) { create(:tax_category, is_default: false) }

    it 'does not overwrite explicit tax_category_id' do
      product = Spree::Product.new(
        name: 'Test',
        store: store,
        tax_category_id: custom_tc.id
      )
      product.save!

      expect(product.reload.tax_category).to eq(custom_tc)
    end

    it "refuses a move to another store while a variant keeps the old store's tax category" do
      product = create(:product, store: store)
      create(:variant, product: product, tax_category: product.tax_category)
      other_store = create(:store)

      product.assign_attributes(store: other_store, tax_category: nil)

      expect(product).not_to be_valid
      expect(product.errors[:tax_category]).to be_present
    end

    it 'refuses a tax category from another store' do
      product = build(:product, store: store, tax_category: create(:tax_category, store: create(:store)))

      expect(product).not_to be_valid
      expect(product.errors[:tax_category]).to be_present
    end

    it "takes the store's default when the store is set after the product is built" do
      other_store = create(:store)
      other_default = create(:tax_category, store: other_store, is_default: true)
      product = Spree::Product.new(name: 'Test')
      product.store = other_store
      product.save!

      expect(product.reload.tax_category).to eq(other_default)
    end

    it 'keeps an explicitly written category that matches the automatic default' do
      default_category = create(:tax_category, store: store, is_default: true)
      product = Spree::Product.new(name: 'Test', store: store)

      product.assign_attributes(tax_category_id: default_category.id, store: create(:store))

      expect(product).not_to be_valid
      expect(product.errors[:tax_category]).to be_present
    end

    it "restores the store's default after passing through a store that has none" do
      store_default = create(:tax_category, store: store, is_default: true)
      product = Spree::Product.new(name: 'Test', store: store)

      store_without_default = create(:store)
      store_without_default.tax_categories.update_all(is_default: false)

      product.store = store_without_default
      product.valid?
      product.store = store
      product.valid?

      expect(product[:tax_category_id]).to eq(store_default.id)
    end

    it "accepts a store move that corrects its variants' categories in the same save" do
      product = create(:product, store: store)
      variant = create(:variant, product: product, tax_category: product.tax_category)
      other_store = create(:store)
      other_category = create(:tax_category, store: other_store)

      product.variants.detect { |loaded| loaded.id == variant.id }.tax_category = other_category
      product.assign_attributes(store: other_store, tax_category: other_category)
      product.valid?

      expect(product.errors[:tax_category]).to be_empty
    end

    it 'accepts a store move that destroys the foreign-category variant through nested attributes' do
      product = create(:product, store: store)
      variant = create(:variant, product: product, tax_category: product.tax_category)
      other_store = create(:store)
      product = Spree::Product.find(product.id)

      product.variants_attributes = [{ id: variant.id, _destroy: '1', prices_attributes: [{ id: variant.prices.first.id }] }]
      product.assign_attributes(store: other_store, tax_category: create(:tax_category, store: other_store))
      product.valid?

      expect(product.errors[:tax_category]).to be_empty
    end

    it "takes the final store's default when the store changes again after a validation" do
      store_default = create(:tax_category, store: store, is_default: true)
      other_store = create(:store)
      create(:tax_category, store: other_store, is_default: true)
      product = Spree::Product.new(name: 'Test', store: store)

      product.store = other_store
      product.valid?
      product.tax_category
      product.store = store
      product.valid?

      expect(product.errors[:tax_category]).to be_empty
      expect(product.tax_category).to eq(store_default)
    end
  end

  context 'Channels' do
    let!(:product) { create(:product, store: store) }
    let(:default_channel) { store.default_channel }
    let(:publication) { product.product_publications.find_by(channel: default_channel) }
    let(:target) { 1.week.from_now.change(usec: 0) }

    before do
      allow(Spree::Deprecation).to receive(:warn)
    end

    context '#available_on=' do
      it 'emits a deprecation warning' do
        product.available_on = target
        expect(Spree::Deprecation).to have_received(:warn).with(/available_on=.*deprecated/)
      end

      it 'still writes the legacy column for backward-compatible reads' do
        product.update!(available_on: target)
        expect(product.reload.available_on).to eq(target)
      end

      it 'cascades to published_at on every publication via autosave' do
        product.update!(available_on: target)
        expect(publication.reload.published_at).to eq(target)
      end
    end

    context '#discontinue_on=' do
      it 'emits a deprecation warning' do
        product.discontinue_on = target
        expect(Spree::Deprecation).to have_received(:warn).with(/discontinue_on=.*deprecated/)
      end

      it 'cascades to unpublished_at on every publication' do
        product.update!(discontinue_on: target)
        expect(publication.reload.unpublished_at).to eq(target)
      end
    end

    context '#product_publications=' do
      let(:pos_channel) { create(:channel, store: store, code: 'pos', name: 'POS') }

      context 'with hash params' do
        it 'creates new publications keyed by channel_id' do
          product.update!(product_publications: [
            { id: publication.prefixed_id, published_at: target },
            { channel_id: pos_channel.prefixed_id, published_at: target }
          ])

          expect(product.product_publications.count).to eq(2)
          expect(product.product_publications.find_by(channel: pos_channel).published_at).to eq(target)
        end

        it 'updates existing publications by prefixed id' do
          product.update!(product_publications: [{ id: publication.prefixed_id, published_at: target }])

          expect(publication.reload.published_at).to eq(target)
        end

        it 'removes publications not in the payload' do
          # Add a second publication on pos_channel, then submit a payload that
          # only mentions the original — the pos one should be destroyed.
          product.product_publications.create!(channel: pos_channel)
          product.update!(product_publications: [{ id: publication.prefixed_id }])

          expect(product.product_publications.reload.pluck(:id)).to eq([publication.id])
        end

        it 'defers creation on new records' do
          new_product = build(:product, store: store)
          new_product.product_publications = [{ channel_id: store.default_channel.prefixed_id, published_at: target }]
          new_product.save!

          expect(new_product.product_publications.count).to eq(1)
          expect(new_product.product_publications.first.published_at).to eq(target)
        end
      end

      context 'with ProductPublication objects' do
        let(:fresh) { create(:product, store: store) }
        let!(:pub) { fresh.product_publications.find_by(channel: store.default_channel) }

        before { create(:channel, store: store).add_products(fresh.id) }

        it 'takes off the publications left out when the product saves' do
          fresh.product_publications = [pub]

          expect(fresh.reload.product_publications.count).to eq(2)
          fresh.product_publications = [pub]
          fresh.save!
          expect(fresh.reload.product_publications).to eq([pub])
        end

        it 'changes nothing when the product fails to save' do
          fresh.product_publications = [pub]
          fresh.name = ''

          expect(fresh.save).to be(false)
          expect(fresh.reload.product_publications.count).to eq(2)
        end
      end

      context 'cross-store isolation' do
        it 'raises for a channel that belongs to another store and changes nothing' do
          foreign_channel = create(:channel, store: create(:store), code: 'foreign')

          expect do
            product.update(product_publications: [{ channel_id: pos_channel.prefixed_id }, { channel_id: foreign_channel.prefixed_id }])
          end.to raise_error(ActiveRecord::RecordNotFound)

          expect(product.reload.channels).not_to include(pos_channel, foreign_channel)
        end
      end

      context 'idempotency and detach' do
        it 'is idempotent when re-sending an existing channel by channel_id' do
          existing = product.product_publications.create!(channel: pos_channel)

          expect {
            product.update!(product_publications: [{ channel_id: pos_channel.prefixed_id }])
          }.not_to raise_error

          expect(product.product_publications.where(channel_id: pos_channel.id).pluck(:id)).to eq([existing.id])
        end

        it 'detaches every channel when given an empty array' do
          product.product_publications.create!(channel: pos_channel)

          product.update!(product_publications: [])

          expect(product.product_publications.reload).to be_empty
        end

        it 'changes nothing until the product saves, and nothing when the save fails' do
          product.product_publications = []
          expect(Spree::ProductPublication.where(product_id: product.id)).not_to be_empty

          product.name = ''
          expect(product.save).to be(false)
          expect(Spree::ProductPublication.where(product_id: product.id)).not_to be_empty
        end

        it 'is also written as `publications`, the name categories and collections use' do
          product.update!(publications: [{ channel_id: pos_channel.prefixed_id }])

          expect(product.reload.publications.map(&:channel)).to contain_exactly(pos_channel)
        end
      end
    end
  end

  describe '.search' do
    let!(:matching) { create(:product, name: 'Unrelated Name', store: store) }
    let!(:other) { create(:product, name: 'Other Product', store: store) }
    let!(:definition) do
      create(:custom_field_definition, :short_text_field, :searchable,
             namespace: 'custom', key: 'pinyin_name')
    end

    before do
      matching.set_custom_field(definition, 'hong-ku-zi')
      other.set_custom_field(definition, 'something-else')
    end

    it 'finds products by searchable custom_field value via plain SQL' do
      expect(described_class.search('hong-ku')).to include(matching)
      expect(described_class.search('hong-ku')).not_to include(other)
    end

    it 'skips admin-only custom fields for shoppers' do
      definition.update!(storefront_visible: false)

      expect(described_class.search('hong-ku', store, audience: :store)).not_to include(matching)
      expect(described_class.search('hong-ku', store)).to include(matching)
    end
  end

  describe '#line_item_custom_field_definitions' do
    let(:product_type) { create(:product_type) }
    let(:product) { create(:product, product_type: product_type) }
    let(:store) { product_type.store }

    it "lists the fields customers fill in, in the type's order, required as the type says" do
      gift_note = create(:custom_field_definition, :for_line_item, store: store, key: 'gift_note')
      engraving = create(:custom_field_definition, :for_line_item, store: store)
      own_field = create(:custom_field_definition, store: store, key: 'material')
      product_type.product_type_custom_field_definitions.create!(custom_field_definition: engraving, sort_order: 0, required: true)
      product_type.product_type_custom_field_definitions.create!(custom_field_definition: gift_note, sort_order: 1)
      product_type.product_type_custom_field_definitions.create!(custom_field_definition: own_field, sort_order: 2)

      fields = product.reload.line_item_custom_field_definitions

      expect(fields.map(&:key)).to eq(%w[engraving gift_note])
      expect(fields.map(&:required?)).to eq([true, false])
    end

    it 'is empty for a product without a type' do
      expect(create(:product).line_item_custom_field_definitions).to eq([])
    end
  end
end
