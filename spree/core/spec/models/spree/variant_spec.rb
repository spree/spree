require 'spec_helper'

describe Spree::Variant, type: :model do
  let(:store) { @default_store }
  let(:variant) { create(:variant, product: create(:base_product)) }

  it_behaves_like 'metadata'
  it_behaves_like 'lifecycle events'

  context 'validations' do
    it 'rejects a negative price' do
      expect { variant.set_price(variant.cost_currency, -1) }.to raise_error(ActiveRecord::RecordInvalid)
    end

    it 'allows a price of 0' do
      variant.set_price(variant.cost_currency, 0)
      expect(variant.price_in(variant.cost_currency).amount).to eq(0)
    end

    context 'SKU' do
      describe 'normalizes' do
        it 'strips leading and trailing whitespace' do
          variant = build(:variant, sku: '  TEST-SKU  ')
          expect(variant.sku).to eq('TEST-SKU')
        end

        it 'preserves empty string (does not convert to nil)' do
          variant = build(:variant, sku: '   ')
          expect(variant.sku).to eq('')
        end
      end

      context 'default behaviour' do
        context 'invalid' do
          let(:variant_2) { build(:variant, sku: variant.sku) }

          it 'with the same SKU' do
            expect(variant_2.valid?).to eq(false)
          end
        end

        context 'valid' do
          let(:variant_2) { build(:variant, sku: 'OTHER-SKU') }

          it 'with different SKU' do
            expect(variant_2.valid?).to eq(true)
          end

          it 'without SKU' do
            variant_2.sku = ''
            expect(variant_2.valid?).to eq(true)
          end
        end
      end

      context 'disabled validation' do
        before do
          stub_store_preferences(disable_sku_validation: true)
        end

        after do
          stub_store_preferences(disable_sku_validation: false)
        end

        context 'valid' do
          let(:variant_2) { build(:variant, sku: 'OTHER-SKU') }

          it 'with the same SKU' do
            expect(variant_2.valid?).to eq(true)
          end

          it 'without SKU' do
            variant_2.sku = ''
            expect(variant_2.valid?).to eq(true)
          end
        end
      end
    end

    it 'validates the dimensions unit' do
      expect(build(:variant, dimensions_unit: nil)).to be_valid

      expect(build(:variant, dimensions_unit: 'mm')).to be_valid
      expect(build(:variant, dimensions_unit: 'cm')).to be_valid
      expect(build(:variant, dimensions_unit: 'in')).to be_valid
      expect(build(:variant, dimensions_unit: 'ft')).to be_valid

      expect(build(:variant, dimensions_unit: 'oz')).to be_invalid
      expect(build(:variant, dimensions_unit: 'lb')).to be_invalid
    end

    it 'validates the weight unit' do
      expect(build(:variant, weight_unit: nil)).to be_valid

      expect(build(:variant, weight_unit: 'g')).to be_valid
      expect(build(:variant, weight_unit: 'kg')).to be_valid
      expect(build(:variant, weight_unit: 'lb')).to be_valid
      expect(build(:variant, weight_unit: 'oz')).to be_valid

      expect(build(:variant, weight_unit: 'mm')).to be_invalid
      expect(build(:variant, weight_unit: 'ft')).to be_invalid
    end
  end

  context 'after create' do
    let!(:product) { create(:product) }

    it 'propagate to stock items' do
      expect_any_instance_of(Spree::StockLocation).to receive(:propagate_variant)
      create(:variant, product: product)
    end

    it "does not propagate into another seller's location" do
      seller = create(:seller, store: product.store)
      location = create(:stock_location, store: product.store, seller: seller, propagate_all_variants: true)

      # Not the factory: it seeds every location itself.
      variant = product.variants.create!(sku: 'SELLER-PROPAGATION')

      expect(location.stock_levels.where(variant_id: variant.id)).to be_empty
    end

    it 'keeps the stock a new variant is given at a location that stocks every variant' do
      location = Spree::StockLocation.create!(name: 'Propagating', store: product.store, propagate_all_variants: true)

      variant = product.variants.create!(
        sku: 'OWN-STOCK', stock_levels_attributes: [{ stock_location_id: location.prefixed_id, count_on_hand: 5 }]
      )

      expect(location.stock_levels.where(variant: variant).pluck(:count_on_hand)).to eq([5])
    end

    context 'stock location has disable propagate all variants' do
      before { Spree::StockLocation.update_all propagate_all_variants: false }

      it 'propagate to stock items' do
        expect_any_instance_of(Spree::StockLocation).not_to receive(:propagate_variant)
        product.variants.create
      end
    end


    describe '#create_default_stock_level' do
      let(:new_variant) { product.variants.create(track_inventory: track_inventory) }

      context 'when not tracking inventory' do
        let(:track_inventory) { false }

        it 'creates a default stock item' do
          new_variant

          expect(new_variant.reload.stock_levels.count).to eq(1)
          expect(new_variant.stock_levels[0].count_on_hand).to eq(0)
          expect(new_variant.stock_levels[0].backorderable).to eq(false)
        end

        context 'when variant is created along with a stock item' do
          let(:new_variant) do
            product.variants.create(
              track_inventory: track_inventory,
              stock_levels_attributes: {
                '0' => {
                  stock_location_id: create(:stock_location).id,
                  count_on_hand: 10,
                  backorderable: true
                }
              }
            )
          end

          it 'does not create an another stock item' do
            new_variant

            expect(new_variant.reload.stock_levels.count).to eq(1)
            expect(new_variant.stock_levels[0].count_on_hand).to eq(10)
            expect(new_variant.stock_levels[0].backorderable).to eq(true)
          end
        end
      end

      context 'when tracking inventory' do
        let(:track_inventory) { true }

        it 'does not create a default stock item' do
          new_variant
          expect(new_variant.reload.stock_levels.count).to eq(0)
        end
      end

      context 'existing variant' do
        let(:variant) { create(:variant, product: product, track_inventory: true) }

        # clear out previous stock items
        before do
          variant.stock_levels.delete_all
        end

        it 'creates a default stock item' do
          expect { variant.update!(track_inventory: false) }.to change(variant.stock_levels, :count).by(1)
        end
      end
    end
  end

  describe '#set_stock' do
    let!(:variant) { create(:variant) }
    let(:stock_location) { variant.stock_levels.first.stock_location }
    let(:stock_level) { variant.stock_levels.first }

    it 'writes the difference as an adjustment with the default reason' do
      count_before = stock_level.count_on_hand

      expect { variant.set_stock(25, nil, stock_location) }.
        to change { stock_level.reload.count_on_hand }.to(25)

      movement = stock_level.stock_movements.adjusted.last
      expect(movement).to have_attributes(kind: 'adjusted', quantity: 25 - count_before, reason: 'Manual adjustment')
    end

    it 'writes nothing when the count is unchanged' do
      expect { variant.set_stock(stock_level.count_on_hand, nil, stock_location) }.
        not_to change { stock_level.stock_movements.count }
    end

    it 'refuses a negative count' do
      expect { variant.set_stock(-1, nil, stock_location) }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe 'after_update_commit :handle_track_inventory_change' do
    let!(:product) { create(:product) }

    context 'when not tracking inventory' do
      subject { variant.update!(track_inventory: false) }

      let!(:variant) { create(:variant, product: product, track_inventory: true) }
      let!(:stock_level) { create(:stock_level, variant: variant, count_on_hand: 100) }

      it 'updates stock level count on hand to 0' do
        expect { subject }.to change { stock_level.reload.count_on_hand }.from(110).to(0)
      end

      # Writing the stock away is a stock decision, so it belongs in the log
      # rather than disappearing through a bulk column update.
      it 'records the write-off as an adjustment' do
        subject

        movement = stock_level.stock_movements.adjusted.last
        expect(movement).to have_attributes(quantity: -110, reason: 'Manual adjustment')
      end
    end

    context 'when tracking inventory' do
      subject { variant.update!(track_inventory: true) }

      let!(:variant) { create(:variant, product: product, track_inventory: false) }
      let!(:stock_level) { create(:stock_level, variant: variant, count_on_hand: 100) }

      it 'keeps stock items' do
        expect { subject }.not_to change(variant.stock_levels, :count)
      end
    end
  end

  describe 'scope' do
    describe '.available_at_stock_location' do
      let(:store) { Spree::Store.default }
      let(:source) { create(:stock_location, store: store, propagate_all_variants: false) }
      let(:elsewhere) { create(:stock_location, store: store, propagate_all_variants: false) }
      let(:stocked) { create(:variant) }
      let(:empty) { create(:variant) }
      let(:stocked_elsewhere) { create(:variant) }

      before do
        source.restock(stocked, 4)
        source.stock_level_or_create(empty)
        elsewhere.restock(stocked_elsewhere, 9)
      end

      it 'is the variants that warehouse could send, and no others' do
        available = Spree::Variant.available_at_stock_location(source.prefixed_id)

        expect(available).to include(stocked)
        expect(available).not_to include(empty, stocked_elsewhere)
      end

      # Ransack hands a scope whatever the client sent, and the controller only
      # decodes keys carrying a predicate suffix — so this one decodes its own.
      it 'takes a raw id as readily as a prefixed one' do
        expect(Spree::Variant.available_at_stock_location(source.id)).to include(stocked)
      end

      it 'drops a variant once its stock is promised to an order' do
        level = source.stock_level(stocked.id)
        level.update!(allocated_count: level.count_on_hand)

        expect(Spree::Variant.available_at_stock_location(source.prefixed_id)).not_to include(stocked)
      end

      # The scope is ransackable, so the argument is whatever a client sent.
      it 'selects nothing for an ID belonging to another model' do
        expect(Spree::Variant.available_at_stock_location(stocked.product.prefixed_id)).to be_empty
      end

      it 'selects nothing for a value that is no ID at all' do
        expect(Spree::Variant.available_at_stock_location('not-an-id')).to be_empty
      end
    end

    describe '.not_discontinued' do
      context 'when discontinued' do
        let!(:discontinued_variant) { create(:variant, discontinue_on: Time.current - 1.day) }

        it { expect(Spree::Variant.not_discontinued).not_to include(discontinued_variant) }
      end

      context 'when not discontinued' do
        let!(:variant_2) { create(:variant, discontinue_on: Time.current + 1.day) }

        it { expect(Spree::Variant.not_discontinued).to include(variant_2) }
      end

      context 'when discontinue_on not present' do
        let!(:variant_2) { create(:variant, discontinue_on: nil) }

        it { expect(Spree::Variant.not_discontinued).to include(variant_2) }
      end
    end

    describe '.not_deleted' do
      context 'when deleted' do
        let!(:deleted_variant) { create(:variant, deleted_at: Time.current) }

        it { expect(Spree::Variant.not_deleted).not_to include(deleted_variant) }
      end

      context 'when not deleted' do
        let!(:variant_2) { create(:variant, deleted_at: nil) }

        it { expect(Spree::Variant.not_deleted).to include(variant_2) }
      end
    end

    describe '.for_currency_and_available_price_amount' do
      let(:currency) { 'EUR' }

      context 'when price with currency present' do
        context 'when price has amount' do
          let!(:price_1) { create(:price, currency: currency, variant: variant, amount: 10) }

          it { expect(Spree::Variant.for_currency_and_available_price_amount(currency)).to include(variant) }
        end

        context 'when price do not have amount' do
          before do
            allow(Spree::Config).to receive(:allow_empty_price_amount).and_return(true)
          end

          let!(:price_1) { create(:price, currency: currency, variant: variant, amount: nil) }

          it { expect(Spree::Variant.for_currency_and_available_price_amount(currency)).not_to include(variant) }
        end
      end

      context 'when price with currency not present' do
        let!(:unavailable_currency) { 'INR' }

        context 'when price has amount' do
          let!(:price_1) { create(:price, currency: unavailable_currency, variant: variant, amount: 10) }

          it { expect(Spree::Variant.for_currency_and_available_price_amount(currency)).not_to include(variant) }
        end

        context 'when price do not have amount' do
          before do
            allow(Spree::Config).to receive(:allow_empty_price_amount).and_return(true)
          end

          let!(:price_1) { create(:price, currency: unavailable_currency, variant: variant, amount: nil) }

          it { expect(Spree::Variant.for_currency_and_available_price_amount(currency)).not_to include(variant) }
        end
      end

      context 'when currency parameter is nil' do
        it 'falls back to the default store currency' do
          expect(Spree::Variant.for_currency_and_available_price_amount).to include(variant)
        end
      end
    end

    describe '.search' do
      # Free-text variant search used by the admin spreadsheet — ORs the
      # variant's SKU, parent product's name, and any option-value
      # presentation. Backed by `Spree::Searchable#search_condition`, so
      # LIKE-wildcard escaping is handled centrally.
      let(:product) { create(:product, name: 'Crewneck Sweater') }

      context 'with a product whose name reads like a boolean' do
        let!(:true_product) { create(:product, name: 'True Religion Jeans') }

        it 'returns nothing for a non-text query instead of searching its string form' do
          expect(described_class.search(true)).to be_empty
          expect(described_class.search(['true'])).to be_empty
        end

        it 'searches the words typed through Ransack, uncast' do
          expect(described_class.ransack(search: 'true').result).to include(true_product.default_variant)
        end
      end

      let(:color_type) do
        Spree::OptionType.find_by(name: 'spec-color') ||
          create(:option_type, name: 'spec-color', label: 'Color')
      end
      let(:size_type) do
        Spree::OptionType.find_by(name: 'spec-size') ||
          create(:option_type, name: 'spec-size', label: 'Size')
      end
      let(:red) do
        color_type.option_values.find_by(name: 'red') ||
          create(:option_value, option_type: color_type, name: 'red', label: 'Red')
      end
      let(:xl) do
        size_type.option_values.find_by(name: 'xl') ||
          create(:option_value, option_type: size_type, name: 'xl', label: 'XL')
      end
      let!(:red_xl_variant) do
        v = create(:variant, product: product, sku: 'SWEATER-RED-XL')
        v.option_values << [red, xl]
        v
      end
      let!(:other_product) { create(:product, name: 'Plain Tee') }
      let!(:other_variant) { create(:variant, product: other_product, sku: 'TEE-001') }

      it 'matches by SKU substring' do
        expect(described_class.search('SWEATER')).to include(red_xl_variant)
        expect(described_class.search('SWEATER')).not_to include(other_variant)
      end

      it 'matches by parent product name (case-insensitive)' do
        expect(described_class.search('crewneck')).to include(red_xl_variant)
      end

      it 'matches by option-value presentation' do
        # "Red" hits the SKU too; assert against an option-value-only
        # variant to prove the option-value branch fires independently.
        blue = color_type.option_values.find_by(name: 'blue') ||
               create(:option_value, option_type: color_type, name: 'blue', label: 'Blue')
        plain_blue = create(:variant, product: other_product, sku: 'TEE-002', option_values: [blue])
        expect(described_class.search('Blue')).to include(plain_blue)
        expect(described_class.search('Blue')).not_to include(other_variant)
      end

      it 'returns none for blank queries' do
        expect(described_class.search('')).to be_empty
        expect(described_class.search(nil)).to be_empty
      end

      it 'returns none for queries under the 3-char floor' do
        expect(described_class.search('Re')).to be_empty
      end

      it 'returns each matching variant exactly once even with multiple matching option values' do
        # Both "Red" and "XL" presentations live on the same variant; the
        # underlying join would return one row per option_value match
        # without the `.distinct` in the scope.
        results = described_class.search('SWEATER').to_a
        expect(results.count(red_xl_variant)).to eq(1)
      end

      it 'escapes LIKE wildcards in the query' do
        # `john_doe` should not be treated as `john<any>doe`.
        create(:variant, product: product, sku: 'JOHNxDOE')
        expect(described_class.search('john_doe').pluck(:sku)).not_to include('JOHNxDOE')
      end
    end

    describe '.active' do
      def variant_priced_in_eur(attributes = {})
        create(:variant, attributes).tap { |record| create(:price, variant: record, currency: 'EUR', amount: 10) }
      end

      it 'returns variants that are not discontinued, not deleted and priced in the currency' do
        active = variant_priced_in_eur
        discontinued = variant_priced_in_eur(discontinue_on: 1.day.ago)
        deleted = variant_priced_in_eur.tap(&:destroy)
        unpriced = create(:variant)

        expect(Spree::Variant.active('EUR')).to include(active)
        expect(Spree::Variant.active('EUR')).not_to include(discontinued, deleted, unpriced)
      end
    end
  end

  context 'product has other variants' do
    describe 'option value accessors' do
      before do
        @multi_variant = FactoryBot.create :variant, product: variant.product
        variant.product.reload
      end

      let(:multi_variant) { @multi_variant }

      it 'sets option value' do
        expect(multi_variant.option_value('media_type')).to be_nil

        multi_variant.set_option_value('media_type', 'DVD')
        expect(multi_variant.option_value('media_type')).to eql 'DVD'

        multi_variant.set_option_value('media_type', 'CD')
        expect(multi_variant.option_value('media_type')).to eql 'CD'
      end

      it 'links the product to the option type it sets' do
        multi_variant.set_option_value('media_type', 'DVD', 2)

        link = Spree::ProductOptionType.find_by!(product: multi_variant.product)
        expect(link.option_type.name).to eq('media_type')
        expect(link.position).to eq(2)
      end

      it "leaves the option type's own position alone" do
        option_type = create(:option_type, name: 'media_type', store: multi_variant.product.store)

        expect { multi_variant.set_option_value('media_type', 'DVD', 5) }.not_to(change { option_type.reload.position })
      end

      it 'links the option type when a value changes on a product missing the link' do
        multi_variant.set_option_value('media_type', 'DVD')
        Spree::ProductOptionType.where(product: multi_variant.product).delete_all
        multi_variant.product.product_option_types.reset

        expect { multi_variant.set_option_value('media_type', 'CD') }.to(change { multi_variant.product.reload.updated_at })

        expect(multi_variant.product.reload.option_types.map(&:name)).to eq(['media_type'])
      end

      # Resending an unchanged value saves nothing on the variant, so only the
      # repaired link can tell caches the product changed.
      it 'touches the product when it repairs a link for an unchanged value' do
        multi_variant.set_option_value('media_type', 'DVD')
        Spree::ProductOptionType.where(product: multi_variant.product).delete_all
        multi_variant.product.product_option_types.reset

        travel 1.minute do
          expect { multi_variant.set_option_value('media_type', 'DVD') }.to(change { multi_variant.product.reload.updated_at })
        end
        expect(multi_variant.product.option_types.map(&:name)).to eq(['media_type'])
      end

      it "never attaches another store's option type of the same name" do
        foreign = create(:option_type, name: 'media_type', store: create(:store))

        multi_variant.set_option_value('media_type', 'DVD')

        option_type = multi_variant.option_values.first.option_type
        expect(option_type).not_to eq(foreign)
        expect(option_type.store).to eq(multi_variant.product.store)
        expect(foreign.option_values).to be_empty
      end

      it 'does not duplicate associated option values when set multiple times' do
        multi_variant.set_option_value('media_type', 'CD')

        expect do
          multi_variant.set_option_value('media_type', 'DVD')
          multi_variant.set_option_value('media_type ', ' DVD ')
          multi_variant.set_option_value('Media_Type  ', ' dvd ')
        end.not_to change(multi_variant.option_values, :count)

        expect do
          multi_variant.set_option_value('coolness_type', 'awesome')
        end.to change(multi_variant.option_values, :count).by(1)
      end
    end
  end

  describe '#cost_price=' do
    it 'stores a canonical decimal exactly under a comma-decimal locale' do
      record = variant
      I18n.with_locale(:nl) { record.cost_price = '8.50' }
      expect(variant.cost_price).to eq(BigDecimal('8.50'))
    end

    it 'keeps the value when given a blank' do
      variant.cost_price = '8.50'
      variant.cost_price = ''
      expect(variant.cost_price).to eq(BigDecimal('8.50'))
    end

    it 'clears the value when given nil' do
      variant.cost_price = '8.50'
      variant.cost_price = nil
      expect(variant.cost_price).to be_nil
    end
  end

  describe '#in_stock_or_backorderable?' do
    subject { variant.in_stock_or_backorderable? }

    let!(:variant) { create(:variant) }

    context 'when variant has no stock items' do
      before { Spree::StockLevel.delete_all }

      it { expect(subject).to eq(false) }
    end

    context 'when variant has stock items' do
      let!(:variant2) { create(:variant) }

      before { Spree::StockLevel.update_all(backorderable: false) }

      context 'when variant stock items count_on_hand > 0' do
        before { variant.stock_levels.first.set_count_on_hand(1) }

        it { expect(subject).to eq(true) }
      end

      context 'when variant stock items count_on_hand <= 0' do
        before { variant.stock_levels.first.set_count_on_hand(0) }

        it { expect(subject).to eq(false) }

        context 'when variant track_inventory = false' do
          before { variant.update(track_inventory: false) }

          it { expect(subject).to eq(true) }
        end

        context 'when variant track_inventory = true' do
          it { expect(variant.in_stock_or_backorderable?).to eq(false) }

          context 'with some variant stock item having backorderable = true' do
            before { variant.stock_levels.first.update(backorderable: true) }

            it { expect(subject).to eq(true) }
          end
        end
      end
    end
  end

  describe '#set_price' do
    it 'stores a canonical amount exactly' do
      variant.set_price('USD', '1599.99')
      expect(variant.price_in('USD').amount).to eq(BigDecimal('1599.99'))
    end
  end

  describe '#weight=' do
    it 'stores a canonical decimal exactly under a comma-decimal locale' do
      record = variant
      I18n.with_locale(:nl) { record.weight = '0.2' }
      expect(variant.weight).to eq(BigDecimal('0.2'))
    end
  end

  describe '#cost_currency' do
    context 'when cost currency is nil' do
      before { variant.cost_currency = nil }

      it 'populates cost currency with the default value on save' do
        variant.save!
        expect(variant.cost_currency).to eql 'USD'
      end
    end
  end

  describe '#price_in' do
    subject { variant.price_in(currency).display_amount }

    before do
      create(:price, variant: variant, currency: 'EUR', amount: 33.33)
    end

    context 'when currency is not specified' do
      let(:currency) { nil }

      it 'returns 0' do
        expect(subject.to_s).to eql '$0.00'
      end
    end

    context 'when currency is EUR' do
      let(:currency) { 'EUR' }

      it 'returns the value in the EUR' do
        expect(subject.to_s).to eql '€33.33'
      end
    end

    context 'when currency is USD' do
      let(:currency) { 'USD' }

      it 'returns the value in the USD' do
        expect(subject.to_s).to eql '$19.99'
      end
    end

    context 'when the prices were preloaded and the variant has none' do
      it 'answers from memory without querying' do
        unpriced = described_class.includes(:prices).find(create(:variant, price: nil).id)
        queries = 0
        subscription = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
          queries += 1 if payload[:name].to_s.include?('Price') && !payload[:cached]
        end

        expect(unpriced.price_in('USD').amount).to be_nil
        expect(queries).to eq(0)
      ensure
        ActiveSupport::Notifications.unsubscribe(subscription)
      end
    end

    context 'when there is no price with present amount in given currency' do
      let(:currency) { 'GBP' }

      before do
        variant.prices.create(currency: 'GBP', amount: nil)
      end

      it 'returns 0' do
        expect(subject.to_s).to eql '£0.00'
      end
    end

    context 'when price exists in a price list' do
      let(:currency) { 'GBP' }
      let(:price_list) { create(:price_list) }

      before do
        create(:price, variant: variant, currency: 'GBP', amount: 50.00, price_list: price_list)
      end

      it 'does not return price list price' do
        expect(subject.to_s).to eql '£0.00'
      end

      context 'when base price also exists' do
        before do
          create(:price, variant: variant, currency: 'GBP', amount: 25.00)
        end

        it 'returns the base price, not the price list price' do
          expect(subject.to_s).to eql '£25.00'
        end
      end
    end
  end

  describe '#set_price' do
    let(:currency) { 'GBP' }

    it 'creates a base price for the currency' do
      variant.set_price(currency, 25.00)

      price = variant.prices.find_by(currency: currency)
      expect(price.amount).to eq(25.00)
      expect(price.price_list_id).to be_nil
    end

    it 'updates existing base price' do
      create(:price, variant: variant, currency: currency, amount: 10.00)

      variant.set_price(currency, 30.00)

      expect(variant.prices.where(currency: currency).count).to eq(1)
      expect(variant.prices.find_by(currency: currency).amount).to eq(30.00)
    end

    it 'does not update price list price' do
      price_list = create(:price_list)
      price_list_price = create(:price, variant: variant, currency: currency, amount: 50.00, price_list: price_list)

      variant.set_price(currency, 25.00)

      expect(variant.prices.where(currency: currency).count).to eq(2)
      expect(price_list_price.reload.amount).to eq(50.00)
      expect(variant.prices.base_prices.find_by(currency: currency).amount).to eq(25.00)
    end

    it 'sets compare_at_amount when provided' do
      variant.set_price(currency, 25.00, 35.00)

      price = variant.prices.find_by(currency: currency)
      expect(price.amount).to eq(25.00)
      expect(price.compare_at_amount).to eq(35.00)
    end

    # A base price must carry an amount, so a currency the merchant left empty
    # is an absent base price rather than one with a nil amount.
    context 'when the amount is blank' do
      it 'does not create a base price' do
        expect { variant.set_price(currency, '') }.not_to raise_error

        expect(variant.prices.base_prices.find_by(currency: currency)).to be_nil
      end

      it 'removes an existing base price' do
        create(:price, variant: variant, currency: currency, amount: 10.00)

        variant.set_price(currency, '')

        expect(variant.prices.base_prices.find_by(currency: currency)).to be_nil
      end

      it 'leaves a price list placeholder alone' do
        price_list = create(:price_list)
        placeholder = create(:price, variant: variant, currency: currency, amount: nil, price_list: price_list)

        variant.set_price(currency, '')

        expect(placeholder.reload).to be_persisted
      end

      it 'does not raise when the prices association is loaded' do
        variant.prices.load

        expect { variant.set_price(currency, '') }.not_to raise_error
      end
    end

    # Guards the PATCH /variants response: when the prices association is
    # eager-loaded for serialization, updating a base price must be visible
    # to readers that branch on `prices.loaded?` (#price_in, #price_for)
    # WITHOUT a reload — the controller serializes the same in-memory variant.
    context 'when the prices association is already loaded' do
      before { create(:price, variant: variant, currency: currency, amount: 10.00) }

      it 'reflects the update in the loaded collection and price readers' do
        variant.prices.load
        expect(variant.prices).to be_loaded

        variant.set_price(currency, 30.00)

        expect(variant.prices.detect { |p| p.currency == currency }.amount).to eq(30.00)
        expect(variant.price_in(currency).amount).to eq(30.00)
        expect(variant.price_for(currency: currency).amount).to eq(30.00)
        expect(variant.prices).to be_loaded
      end
    end
  end

  describe '#on_sale?' do
    subject { variant.on_sale?(currency) }

    let!(:eur_price) { create(:price, variant: variant, currency: 'EUR', amount: 100.00, compare_at_amount: eur_compare_at_amount) }
    let!(:gbp_price) { create(:price, variant: variant, currency: 'GBP', amount: 100.00, compare_at_amount: gbp_compare_at_amount) }
    let(:usd_compare_at_amount) { nil }
    let(:eur_compare_at_amount) { nil }
    let(:gbp_compare_at_amount) { nil }

    before do
      variant.prices.where(currency: 'USD').take.update(amount: 100.00, compare_at_amount: usd_compare_at_amount)
    end

    context 'when existing currency is passed' do
      let(:currency) { 'GBP' }
      let(:gbp_compare_at_amount) { 200.00 }

      it 'checks if variant is discounted in that currency' do
        expect(subject).to be true
      end

      context 'when variant is discounted' do
        let(:currency) { 'EUR' }
        let(:eur_compare_at_amount) { 200.00 }
        let(:gbp_compare_at_amount) { nil }

        it 'returns true' do
          expect(subject).to be true
        end
      end

      context 'when variant is not discounted' do
        let(:currency) { 'EUR' }

        it 'returns false' do
          expect(subject).to be false
        end
      end
    end

    context 'when passed currency does not exist' do
      let(:currency) { 'NON_EXISTING_CURRENCY' }
      let(:usd_compare_at_amount) { 200.00 }
      let(:eur_compare_at_amount) { 200.00 }
      let(:gbp_compare_at_amount) { 200.00 }

      it 'returns false' do
        expect(subject).to be false
      end
    end
  end

  describe '.amount_in' do
    subject { variant.amount_in(currency) }

    before do
      variant.prices << create(:price, variant: variant, currency: 'EUR', amount: 33.33)
    end

    context 'when currency is not specified' do
      let(:currency) { nil }

      it 'returns nil' do
        expect(subject).to be_nil
      end
    end

    context 'when currency is EUR' do
      let(:currency) { 'EUR' }

      it 'returns the value in the EUR' do
        expect(subject).to eq(33.33)
      end
    end

    context 'when currency is USD' do
      let(:currency) { 'USD' }

      it 'returns the value in the USD' do
        expect(subject).to eq(19.99)
      end
    end
  end

  describe '#options' do
    let(:product) { create(:product, option_types: [option_type, option_type2]) }
    let(:variant) { create(:variant, product: product, option_values: [option_value, option_value2]) }
    let!(:option_type2) { create(:option_type, name: 'material') }
    let!(:option_type) { Spree::OptionType.find_by(name: 'size') || create(:option_type, name: 'size') }
    let(:option_value) { create(:option_value, name: 'medium', label: 'M', option_type: option_type) }
    let(:option_value2) { create(:option_value, name: 'wool', label: 'Wool', option_type: option_type2) }

    it 'returns an array of hashes with option type name, value, and presentation ordered by option type position' do
      expect(variant.options).to eq([
                                      {
                                        name: 'size',
                                        value: 'medium',
                                        presentation: 'M'
                                      },
                                      {
                                        name: 'material',
                                        value: 'wool',
                                        presentation: 'Wool'
                                      }
                                    ])
    end
  end

  describe '#options_text' do
    subject(:options_text) { variant.options_text }

    context 'when the variant has no option values' do
      let(:variant) { build(:variant, option_values: []) }

      it 'returns an empty string' do
        expect(options_text).to eql ''
      end
    end

    context 'when the variant has option values' do
      let(:variant) { build(:variant, option_values: [create(:option_value, name: 'Foo', label: 'Foo', option_type: create(:option_type, position: 2, name: 'Foo Type', label: 'Foo Type'))]) }

      it 'returns the options text of the variant' do
        expect(options_text).to eql 'Foo Type: Foo'
      end
    end
  end

  describe 'exchange_name' do
    let!(:no_options_variant) { build(:variant, option_values: []) }
    let!(:variant) { build(:variant, option_values: []) }

    before do
      variant.option_values << create(:option_value, name: 'Foo', label: 'Foo',
                                                     option_type: create(:option_type, position: 2, name: 'Foo Type', label: 'Foo Type'))
      variant.save
    end

    context 'without option values' do
      it 'returns name' do
        expect(no_options_variant.exchange_name).to eql no_options_variant.name
      end
    end

    context 'with option values' do
      it 'returns options text' do
        expect(variant.exchange_name).to eql 'Foo Type: Foo'
      end
    end
  end

  describe 'descriptive_name' do
    let!(:no_options_variant) { build(:variant, option_values: []) }
    let!(:variant) { build(:variant, option_values: []) }

    before do
      variant.option_values << create(:option_value, name: 'Foo', label: 'Foo',
                                                     option_type: create(:option_type, position: 2, name: 'Foo Type', label: 'Foo Type'))
      variant.save
    end

    context 'without option values' do
      it 'returns name' do
        expect(no_options_variant.descriptive_name).to eql no_options_variant.name
      end
    end

    context 'with option values' do
      it 'returns options text with name' do
        expect(variant.descriptive_name).to eql variant.name + ' - Foo Type: Foo'
      end
    end
  end

  describe '#in_stock?' do
    before do
      stub_store_preferences(track_inventory_levels: true)
    end

    context 'when stock_levels are not backorderable' do
      before do
        allow_any_instance_of(Spree::StockLevel).to receive_messages(backorderable: false)
      end

      context 'when stock_levels in stock' do
        before do
          variant.stock_levels.first.update_column(:count_on_hand, 10)
        end

        it 'returns true if stock_levels in stock' do
          expect(variant.in_stock?).to be true
        end
      end

      context 'when stock_levels out of stock' do
        before do
          allow_any_instance_of(Spree::StockLevel).to receive_messages(backorderable: false)
          allow_any_instance_of(Spree::StockLevel).to receive_messages(count_on_hand: 0)
        end

        it 'return false if stock_levels out of stock' do
          expect(variant.in_stock?).to be false
        end
      end
    end

    context 'when stock_levels are backorderable' do
      before do
        allow_any_instance_of(Spree::StockLevel).to receive_messages(backorderable: true)
      end

      context 'when stock_levels out of stock' do
        before do
          allow_any_instance_of(Spree::StockLevel).to receive_messages(count_on_hand: 0)
        end

        it 'in_stock? returns false' do
          expect(variant.in_stock?).to be false
        end

        it 'can_supply? return true' do
          expect(variant.can_supply?).to be true
        end
      end
    end
  end

  describe '#purchasable?' do
    context 'when stock_levels are not backorderable' do
      before do
        allow_any_instance_of(Spree::StockLevel).to receive_messages(backorderable: false)
      end

      context 'when stock_levels in stock' do
        before do
          variant.stock_levels.first.update_column(:count_on_hand, 10)
        end

        it 'returns true if stock_levels in stock' do
          expect(variant.purchasable?).to be true
        end
      end

      context 'when stock_levels out of stock' do
        before do
          allow_any_instance_of(Spree::StockLevel).to receive_messages(count_on_hand: 0)
        end

        it 'return false if stock_levels out of stock' do
          expect(variant.purchasable?).to be false
        end
      end
    end

    context 'when stock_levels are out of stock' do
      before do
        allow_any_instance_of(Spree::StockLevel).to receive_messages(count_on_hand: 0)
      end

      context 'when stock item are backorderable' do
        before do
          allow_any_instance_of(Spree::StockLevel).to receive_messages(backorderable: true)
        end

        it 'returns true if stock_levels are backorderable' do
          expect(variant.purchasable?).to be true
        end
      end
    end
  end

  describe '#purchasable_in?' do
    before { variant.stock_levels.update_all(count_on_hand: 10, backorderable: false) }

    it 'is true for a variant in stock with a price in the currency' do
      expect(variant.purchasable_in?('USD')).to be true
    end

    it 'is false for a variant in stock with no price in the currency' do
      expect(variant.purchasable_in?('EUR')).to be false
    end

    # The cart sells at a price list's or a pricing provider's quote.
    it 'is true for a variant priced only by the quote resolved for the shopper' do
      expect(variant.purchasable_in?('EUR', quote: build(:price, currency: 'EUR', amount: 5))).to be true
    end

    it 'is false for a priced variant nobody can buy' do
      variant.stock_levels.update_all(count_on_hand: 0)

      expect(variant.reload.purchasable_in?('USD')).to be false
    end
  end

  describe '.for_option_filters' do
    let(:product) { create(:product) }
    let!(:priced) { create(:variant, product: product) }
    let!(:unpriced) { create(:variant, product: product, price: nil) }

    it 'keeps only variants priced in the currency' do
      expect(described_class.for_option_filters('USD')).to include(priced)
      expect(described_class.for_option_filters('USD')).not_to include(unpriced)
      expect(described_class.for_option_filters('EUR')).not_to include(priced)
    end

    it 'keeps unpriced variants when the store lists products without a price' do
      stub_store_preferences(show_products_without_price: true)

      expect(described_class.for_option_filters('USD')).to include(priced, unpriced)
    end

    it 'leaves out a discontinued variant' do
      priced.update_column(:discontinue_on, 1.day.ago)

      expect(described_class.for_option_filters('USD')).not_to include(priced)
    end

    context 'when the shopper asks for stock' do
      subject(:variants) { described_class.for_option_filters('USD', in_stock: true) }

      let!(:backorderable) { create(:variant, product: product) }
      let!(:untracked) { create(:variant, product: product, track_inventory: false) }

      before do
        Spree::StockLevel.where(variant: [priced, backorderable, untracked]).update_all(count_on_hand: 0, backorderable: false)
        backorderable.stock_levels.update_all(backorderable: true)
      end

      it 'keeps what Product.in_stock counts as in stock: backorderable or untracked' do
        expect(variants).to include(backorderable, untracked)
        expect(variants).not_to include(priced)
      end

      it 'keeps a variant with stock on hand' do
        priced.stock_levels.update_all(count_on_hand: 2)

        expect(variants).to include(priced)
      end
    end
  end

  describe '#total_on_hand' do
    it 'is infinite if track_inventory_levels is false' do
      stub_store_preferences(track_inventory_levels: false)
      expect(build(:variant).total_on_hand).to eql(Float::INFINITY)
    end
  end

  describe '#tax_category' do
    context 'when tax_category is nil' do
      let(:product) { build(:product) }
      let(:variant) { build(:variant, product: product, tax_category_id: nil) }

      it 'returns the parent products tax_category' do
        expect(variant.tax_category).to eq(product.tax_category)
      end
    end

    context 'when tax_category is set' do
      let(:tax_category) { create(:tax_category) }
      let(:variant) { build(:variant, tax_category: tax_category) }

      it 'returns the tax_category set on itself' do
        expect(variant.tax_category).to eq(tax_category)
      end
    end

    context 'when tax_category belongs to another store' do
      let(:variant) { build(:variant, tax_category: create(:tax_category, store: create(:store))) }

      it 'is not valid' do
        expect(variant).not_to be_valid
        expect(variant.errors[:tax_category]).to be_present
      end
    end

    context "when moved to a product in another store with the old store's tax category" do
      let(:variant) { create(:variant, tax_category: create(:tax_category)) }

      it 'is not valid' do
        variant.product = create(:product, store: create(:store))

        expect(variant).not_to be_valid
        expect(variant.errors[:tax_category]).to be_present
      end
    end

    context 'when tax category is deleted' do
      let(:tax_category) { create(:tax_category) }
      let(:variant) { build(:variant, tax_category: tax_category) }

      before do
        tax_category.destroy
      end

      it 'returns the parent products tax_category' do
        expect(variant.tax_category).to eq(variant.product.tax_category)
      end
    end

    context 'when tax category is deleted also in product' do
      let(:tax_category) { create(:tax_category) }
      let!(:product) { create(:product, tax_category: tax_category) }
      let!(:variant) { create(:variant, product: product, tax_category: tax_category) }

      context 'with default tax category' do
        let!(:default_tax_category) { create(:tax_category, is_default: true) }

        before do
          tax_category.destroy
          product.reload
          variant.reload
        end

        it 'returns the default tax category' do
          expect(variant.tax_category).to eq(default_tax_category)
        end
      end

      context 'without default tax category' do
        before do
          tax_category.destroy
          product.reload
          variant.reload
        end

        it 'returns nil' do
          expect(variant.reload.tax_category).to eq(nil)
        end
      end
    end
  end

  describe 'touching' do
    it 'updates a product' do
      variant.product.update_column(:updated_at, 1.day.ago)
      variant.touch
      expect(variant.product.reload.updated_at).to be_within(3.seconds).of(Time.current)
    end

    context 'when unlinking an option value' do
      let(:option_value) { create(:option_value) }

      before do
        variant.option_values << option_value
        variant.save!
      end

      it 'touches variant' do
        expect(variant).to receive(:touch)

        option_values = variant.option_values - [option_value]
        variant.update(option_values: option_values)
      end
    end
  end

  describe '#should_track_inventory?' do
    it 'does not track inventory when global setting is off' do
      stub_store_preferences(track_inventory_levels: false)

      expect(build(:variant).should_track_inventory?).to eq(false)
    end

    it 'does not track inventory when variant is turned off' do
      stub_store_preferences(track_inventory_levels: true)

      expect(build(:on_demand_variant).should_track_inventory?).to eq(false)
    end

    it 'tracks inventory when global and variant are on' do
      stub_store_preferences(track_inventory_levels: true)

      expect(build(:variant).should_track_inventory?).to eq(true)
    end
  end

  describe 'deleted_at scope' do
    before { variant.destroy && variant.reload }

    it 'has a price if deleted' do
      variant.set_price(variant.cost_currency, 10)
      expect(variant.price_in(variant.cost_currency).amount).to eq(10)
    end
  end

  describe 'stock movements' do
    let!(:movement) { create(:stock_movement, stock_level: variant.stock_levels.first) }

    it 'builds out collection just fine through stock items' do
      expect(variant.stock_movements.to_a).not_to be_empty
    end
  end

  describe 'in_stock scope' do
    it 'returns all in stock variants' do
      in_stock_variant = create(:variant)
      create(:variant) # out_of_stock_variant

      in_stock_variant.stock_levels.first.update_column(:count_on_hand, 10)

      expect(Spree::Variant.in_stock).to eq [in_stock_variant]
    end
  end

  # Cubic meters, converted from the unit the merchant recorded — never the
  # product of the raw columns, which reads inches as centimeters and is out
  # by a factor of sixteen.
  describe '#volume' do
    let(:variant_zero_width) { create(:variant, width: 0) }

    it 'is zero if any dimension parameter is zero' do
      expect(variant_zero_width.volume).to eq 0
    end

    it 'reports cubic meters from the recorded unit' do
      variant = create(:variant, width: 100, height: 100, depth: 100, dimensions_unit: 'cm')

      expect(variant.volume).to eq(BigDecimal('1'))
    end

    it 'reads the same numbers in inches as a larger volume' do
      metric = create(:variant, width: 10, height: 10, depth: 10, dimensions_unit: 'cm')
      imperial = create(:variant, width: 10, height: 10, depth: 10, dimensions_unit: 'in')

      expect(imperial.volume / metric.volume).to be_within(0.01).of(16.387)
    end
  end

  describe '#dimension' do
    let(:variant) { create(:variant) }

    it 'return the dimension if the dimension parameters are different of zero' do
      dimension_expected = variant.width + variant.depth + variant.height
      expect(variant.dimension).to eq dimension_expected
    end
  end

  describe '#discontinue!' do
    let(:variant) { create(:variant) }

    it 'sets the discontinued' do
      variant.discontinue!
      variant.reload
      expect(variant.discontinued?).to be(true)
    end

    it 'changes updated_at' do
      expect { travel(1.second) { variant.discontinue! } }.to change(variant.reload, :updated_at)
    end
  end

  describe '#discontinued?' do
    let(:variant_live) { build(:variant) }
    let(:variant_discontinued) { build(:variant, discontinue_on: Time.now - 1.day) }

    it 'is false' do
      expect(variant_live.discontinued?).to be(false)
    end

    it 'is true' do
      expect(variant_discontinued.discontinued?).to be(true)
    end
  end

  describe '#available?' do
    let(:variant) { create(:variant) }

    context 'when discontinued' do
      before do
        variant.discontinue_on = Time.current - 1.day
      end

      context 'when product is available' do
        before do
          allow(variant.product).to receive(:available?).and_return(true)
        end

        it { expect(variant.available?).to be(false) }
      end

      context 'when product is not available' do
        before do
          allow(variant.product).to receive(:available?).and_return(false)
        end

        it { expect(variant.available?).to be(false) }
      end
    end

    context 'when not discontinued' do
      before do
        variant.discontinue_on = Time.current + 1.day
      end

      context 'when product is available' do
        before do
          allow(variant.product).to receive(:available?).and_return(true)
        end

        it { expect(variant.available?).to be(true) }
      end

      context 'when product is not available' do
        before do
          allow(variant.product).to receive(:available?).and_return(false)
        end

        it { expect(variant.available?).to be(false) }
      end
    end
  end

  describe '#backordered?' do
    let!(:variant) { create(:variant) }

    it 'returns true when out of stock and backorderable' do
      expect(variant.backordered?).to eq(true)
    end

    it 'returns false when out of stock and not backorderable' do
      variant.stock_levels.first.update(backorderable: false)
      expect(variant.backordered?).to eq(false)
    end

    it 'returns false when there is available item in stock' do
      variant.stock_levels.first.update(count_on_hand: 10)
      expect(variant.backordered?).to eq(false)
    end
  end

  describe '#ensure_not_in_complete_orders' do
    let!(:order) { create(:completed_order_with_totals) }
    let!(:line_item) { create(:line_item, order: order, variant: variant) }

    it 'adds error on variant destroy' do
      expect(variant.destroy).to eq false
      expect(variant.errors[:base]).to include I18n.t('activerecord.errors.models.spree/variant.attributes.base.cannot_destroy_if_attached_to_line_items')
    end
  end

  describe '#remove_line_items_from_incomplete_orders' do
    let!(:order) { create(:order) }
    let!(:line_item) { create(:line_item, order: order, variant: variant, quantity: 2) }
    let!(:line_item_2) { create(:line_item, order: order, variant: variant, quantity: 3) }

    before do
      variant.update(track_inventory: false)
    end

    it 'schedules RemoveFromIncompleteOrdersJob' do
      expect(Spree::Variants::RemoveFromIncompleteOrdersJob).to receive(:perform_later).with(variant)
      variant.destroy
    end

    it 'deletes the line items from the order' do
      perform_enqueued_jobs { variant.destroy }
      expect(order.line_items.reload).to be_empty
      expect(order.total).to eq(0)
    end
  end

  describe '#primary_media' do
    let(:variant) { create(:variant) }

    context 'when variant has images' do
      let!(:image) { create(:media, position: 1, viewable: variant) }

      it 'returns the first image' do
        expect(variant.reload.primary_media).to eq(image)
      end
    end

    context 'when variant has no images' do
      it 'returns nil' do
        expect(variant.primary_media).to be_nil
      end
    end
  end

  describe '#secondary_image' do
    let(:variant) { create(:variant) }

    before { allow(Spree::Deprecation).to receive(:warn) }

    context 'with images pinned to the variant' do
      let!(:image1) { create(:media, position: 1, viewable: variant) }
      let!(:image2) { create(:media, position: 2, viewable: variant) }

      it 'returns the second image' do
        expect(variant.secondary_image).to eq(image2)
        expect(Spree::Deprecation).to have_received(:warn).with(/Variant#secondary_image is deprecated/)
      end
    end

    context 'with product-level media linked to the variant' do
      let!(:image1) { create(:media, position: 1, viewable: variant.product) }
      let!(:image2) { create(:media, position: 2, viewable: variant.product) }

      before { variant.associated_media = [image1, image2] }

      it 'reads the gallery rather than variant-pinned images only' do
        expect(variant.reload.secondary_image).to eq(image2)
      end
    end
  end

  describe '#additional_images' do
    let(:variant) { create(:variant) }
    let!(:image1) { create(:media, position: 1, viewable: variant) }
    let!(:image2) { create(:media, position: 2, viewable: variant) }
    let!(:image3) { create(:media, position: 3, viewable: variant) }

    it 'returns all images except the default' do
      expect(Spree::Deprecation).to receive(:warn).with(/Variant#additional_images is deprecated/)
      expect(variant.additional_images).to eq([image2, image3])
    end
  end

  describe '#has_images?' do
    let(:variant) { create(:variant) }

    context 'when variant has no images' do
      it 'returns false' do
        expect(variant.has_images?).to be false
      end
    end

    context 'when variant has images' do
      let!(:image) { create(:media, viewable: variant) }

      it 'returns true' do
        expect(variant.reload.has_images?).to be true
      end
    end

    context 'when images are preloaded' do
      let!(:image) { create(:media, viewable: variant) }

      it 'uses loaded association' do
        loaded_variant = Spree::Variant.includes(:images).find(variant.id)

        expect(loaded_variant.images).to be_loaded
        expect(loaded_variant.has_images?).to be true
      end
    end

    context 'when images are preloaded but empty' do
      it 'returns false' do
        loaded_variant = Spree::Variant.includes(:images).find(variant.id)

        expect(loaded_variant.images).to be_loaded
        expect(loaded_variant.has_images?).to be false
      end
    end
  end

  describe 'counter cache' do
    let(:product) { create(:product) }

    describe 'variant_count on product' do
      it 'decrements when a variant is destroyed' do
        variant = create(:variant, product: product)
        expect {
          variant.destroy
        }.to change { product.reload.variant_count }.from(2).to(1)
      end
    end
  end

  describe '#prices= (hash array)' do
    context 'on persisted variant' do
      it 'upserts prices by currency' do
        variant.prices = [
          { currency: 'USD', amount: 19.99, compare_at_amount: 24.99 },
          { currency: 'EUR', amount: 17.50 }
        ]

        expect(variant.prices.find_by(currency: 'USD').amount.to_f).to eq(19.99)
        expect(variant.prices.find_by(currency: 'USD').compare_at_amount.to_f).to eq(24.99)
        expect(variant.prices.find_by(currency: 'EUR').amount.to_f).to eq(17.50)
      end

      it 'removes base prices for unlisted currencies' do
        variant.set_price('GBP', 15.00)
        variant.prices = [{ currency: 'USD', amount: 10.00 }]

        expect(variant.prices.reload.find_by(currency: 'GBP')).to be_nil
      end

      it 'clears every base price when given an empty array' do
        variant.set_price('USD', 19.99)
        variant.set_price('EUR', 17.50)
        variant.prices = []

        expect(variant.prices.reload.base_prices).to be_empty
      end
    end

    context 'on new variant' do
      let(:new_variant) { build(:variant, product: variant.product) }

      it 'builds prices in memory and saves with variant' do
        new_variant.prices.clear
        new_variant.prices = [
          { currency: 'EUR', amount: 25.00 },
          { currency: 'GBP', amount: 20.00 }
        ]
        new_variant.save!

        expect(new_variant.prices.where(currency: %w[EUR GBP]).count).to eq(2)
        expect(new_variant.prices.find_by(currency: 'GBP').amount.to_f).to eq(20.00)
      end
    end

    context 'with Price objects' do
      it 'passes through to ActiveRecord setter' do
        price = build(:price, currency: 'CAD', amount: 30)
        variant.prices = [price]
        expect(variant.prices).to include(price)
      end
    end
  end

  describe '#stock_levels= (hash array)' do
    let!(:stock_location) { Spree::StockLocation.first || create(:stock_location) }
    let!(:stock_location_2) { create(:stock_location, name: 'Warehouse 2') }

    context 'on persisted variant' do
      it 'upserts stock by location' do
        variant.stock_levels = [
          { stock_location_id: stock_location.id, count_on_hand: 50, backorderable: true }
        ]

        si = variant.stock_levels.find_by(stock_location: stock_location)
        expect(si.count_on_hand).to eq(50)
        expect(si.backorderable).to eq(true)
      end

      it 'accepts prefixed IDs for stock_location_id' do
        variant.stock_levels = [
          { stock_location_id: stock_location.prefixed_id, count_on_hand: 30 }
        ]

        si = variant.stock_levels.find_by(stock_location: stock_location)
        expect(si.count_on_hand).to eq(30)
      end

      it 'soft-deletes stock items for unlisted locations' do
        variant.set_stock(10, false, stock_location)
        variant.set_stock(5, false, stock_location_2)

        variant.stock_levels = [
          { stock_location_id: stock_location.id, count_on_hand: 20 }
        ]

        expect(variant.stock_levels.find_by(stock_location: stock_location).count_on_hand).to eq(20)
        expect(Spree::StockLevel.unscoped.find_by(variant: variant, stock_location: stock_location_2).deleted_at).not_to be_nil
      end
    end

    context 'on new variant' do
      let(:new_variant) { build(:variant, product: variant.product) }

      it 'defers stock_levels creation to after_create' do
        new_variant.stock_levels = [
          { stock_location_id: stock_location.prefixed_id, count_on_hand: 99 }
        ]
        new_variant.save!

        si = new_variant.stock_levels.find_by(stock_location: stock_location)
        expect(si.count_on_hand).to eq(99)
      end
    end
  
    # #stock_levels_attributes= already skips an id that does not resolve, so
    # the two write paths must agree rather than one raising a 500.
    it 'skips a stock location id that does not resolve' do
      variant = create(:variant)

      expect {
        variant.stock_levels = [{ stock_location_id: 'sloc_DoesNotExist', count_on_hand: 4 }]
      }.not_to raise_error
    end

    # The id resolves globally, so without scoping to the product's own store
    # this write sets stock in another store's warehouse.
    it 'does not write stock into a stock location belonging to another store' do
      foreign_location = create(:stock_location, store: create(:store), name: 'Foreign warehouse')

      variant.stock_levels = [{ stock_location_id: foreign_location.prefixed_id, count_on_hand: 7 }]

      level = Spree::StockLevel.unscoped.find_by(variant: variant, stock_location: foreign_location)
      expect(level&.count_on_hand).not_to eq(7)
    end

    it 'does not write it through stock_levels_attributes= either' do
      foreign_location = create(:stock_location, store: create(:store), name: 'Foreign warehouse')

      variant.stock_levels_attributes = [{ stock_location_id: foreign_location.prefixed_id, count_on_hand: 7 }]

      level = Spree::StockLevel.unscoped.find_by(variant: variant, stock_location: foreign_location)
      expect(level&.count_on_hand).not_to eq(7)
    end
  end

  describe '#options=' do
    it 'calls set_option_value for each option hash' do
      product = create(:product)
      v = create(:variant, product: product)

      expect(v).to receive(:set_option_value).with('Color', 'Blue', nil)
      v.options = [{ name: 'Color', value: 'Blue' }]
    end

    it 'skips options with blank name or value' do
      product = create(:product)
      v = create(:variant, product: product)

      expect(v).not_to receive(:set_option_value)
      v.options = [{ name: '', value: 'Blue' }, { name: 'Color', value: '' }]
    end

    it 'defers when product is nil' do
      v = Spree::Variant.new
      v.options = [{ name: 'Color', value: 'Blue' }]

      expect(v.instance_variable_get(:@pending_options)).to eq([{ name: 'Color', value: 'Blue' }])
    end
  end

  describe 'customs classification' do
    let(:variant) { build(:variant) }

    it 'is valid without any customs data' do
      variant.hs_code = nil
      variant.country_of_origin = nil

      expect(variant).to be_valid
    end

    it 'strips non-digits from the hs code' do
      variant.hs_code = '6404.11'
      variant.validate

      expect(variant.hs_code).to eq('640411')
    end

    it 'upcases the country of origin' do
      variant.country_of_origin = 'vn'
      variant.validate

      expect(variant.country_of_origin).to eq('VN')
    end

    it 'rejects an hs code shorter than six digits' do
      variant.hs_code = '64041'

      expect(variant).not_to be_valid
      expect(variant.errors[:hs_code]).to be_present
    end

    it 'rejects an hs code longer than thirteen digits' do
      variant.hs_code = '1' * 14

      expect(variant).not_to be_valid
      expect(variant.errors[:hs_code]).to be_present
    end

    it 'rejects a country of origin that is not a two-letter code' do
      variant.country_of_origin = 'VNM'

      expect(variant).not_to be_valid
      expect(variant.errors[:country_of_origin]).to be_present
    end

    it 'rejects an hs code with no digits instead of blanking it' do
      variant.hs_code = 'ABCDEF'

      expect(variant).not_to be_valid
      expect(variant.errors[:hs_code]).to be_present
    end

    it 'rejects an hs code of accented letters instead of blanking it' do
      variant.hs_code = 'ÉÀÜ'

      expect(variant).not_to be_valid
      expect(variant.errors[:hs_code]).to be_present
    end

    it 'rejects an hs code with letters among its digits' do
      variant.hs_code = '6404A11'

      expect(variant).not_to be_valid
      expect(variant.errors[:hs_code]).to be_present
    end

    it 'rejects a two-letter country of origin that names no country' do
      variant.country_of_origin = 'XX'

      expect(variant).not_to be_valid
      expect(variant.errors[:country_of_origin]).to be_present
    end

    it 'strips any separator from the hs code' do
      variant.hs_code = "6404/11\u00a000"

      expect(variant.hs_code).to eq('64041100')
    end

    it 'still saves a variant whose stored country of origin predates the country list' do
      variant.save!
      variant.update_column(:country_of_origin, 'UK')

      variant.reload.sku = 'LEGACY-ORIGIN'
      expect(variant).to be_valid
    end

    describe '#customs_description_for_declaration' do
      it 'prefers the explicit customs description' do
        variant.customs_description = 'Leather footwear'

        expect(variant.customs_description_for_declaration).to eq('Leather footwear')
      end

      it 'falls back to the product name' do
        variant.customs_description = nil

        expect(variant.customs_description_for_declaration).to eq(variant.name)
      end
    end
  end
end
