require 'spec_helper'

describe Spree::Variant, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:variant) { spree_variants(:large_mug) }

  let(:new_record) do
    option_value = Spree::OptionType.create!(name: 'fabric', label: 'Fabric').option_values.create!(name: 'linen', label: 'Linen')
    Spree::Variant.new(product: spree_products(:shirt), option_values: [option_value], prices: [{ currency: 'USD', amount: 19.99 }])
  end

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
          variant = Spree::Variant.new(
            product: spree_products(:shirt),
            prices: [{ currency: 'USD', amount: 19.99 }],
            sku: '  TEST-SKU  '
          )
          expect(variant.sku).to eq('TEST-SKU')
        end

        it 'preserves empty string (does not convert to nil)' do
          variant = Spree::Variant.new(product: spree_products(:shirt), prices: [{ currency: 'USD', amount: 19.99 }], sku: '   ')
          expect(variant.sku).to eq('')
        end
      end

      context 'default behaviour' do
        context 'invalid' do
          let(:variant_2) do
            Spree::Variant.new(
              product: spree_products(:shirt),
              prices: [{ currency: 'USD', amount: 19.99 }],
              sku: variant.sku
            )
          end

          it 'with the same SKU' do
            expect(variant_2.valid?).to eq(false)
          end
        end

        context 'valid' do
          let(:variant_2) do
            Spree::Variant.new(
              product: spree_products(:shirt),
              prices: [{ currency: 'USD', amount: 19.99 }],
              sku: 'OTHER-SKU'
            )
          end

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
          let(:variant_2) do
            Spree::Variant.new(
              product: spree_products(:shirt),
              prices: [{ currency: 'USD', amount: 19.99 }],
              sku: 'OTHER-SKU'
            )
          end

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
      expect(Spree::Variant.new(
               product: spree_products(:shirt),
               sku: 'SKU-6',
               prices: [{ currency: 'USD', amount: 19.99 }],
               dimensions_unit: nil
             )).to be_valid

      expect(Spree::Variant.new(
               product: spree_products(:cap),
               sku: 'SKU-7',
               prices: [{ currency: 'USD', amount: 19.99 }],
               dimensions_unit: 'mm'
             )).to be_valid
      expect(Spree::Variant.new(
               product: spree_products(:belt),
               sku: 'SKU-8',
               prices: [{ currency: 'USD', amount: 19.99 }],
               dimensions_unit: 'cm'
             )).to be_valid
      expect(Spree::Variant.new(
               product: spree_products(:scarf),
               sku: 'SKU-9',
               prices: [{ currency: 'USD', amount: 19.99 }],
               dimensions_unit: 'in'
             )).to be_valid
      expect(Spree::Variant.new(
               product: spree_products(:gloves),
               sku: 'SKU-10',
               prices: [{ currency: 'USD', amount: 19.99 }],
               dimensions_unit: 'ft'
             )).to be_valid

      expect(Spree::Variant.new(
               product: spree_products(:boots),
               sku: 'SKU-11',
               prices: [{ currency: 'USD', amount: 19.99 }],
               dimensions_unit: 'oz'
             )).to be_invalid
      expect(Spree::Variant.new(
               product: spree_products(:tee),
               sku: 'SKU-12',
               prices: [{ currency: 'USD', amount: 19.99 }],
               dimensions_unit: 'lb'
             )).to be_invalid
    end

    it 'validates the weight unit' do
      expect(Spree::Variant.new(
               product: spree_products(:shirt),
               sku: 'SKU-13',
               prices: [{ currency: 'USD', amount: 19.99 }],
               weight_unit: nil
             )).to be_valid

      expect(Spree::Variant.new(
               product: spree_products(:cap),
               sku: 'SKU-14',
               prices: [{ currency: 'USD', amount: 19.99 }],
               weight_unit: 'g'
             )).to be_valid
      expect(Spree::Variant.new(
               product: spree_products(:belt),
               sku: 'SKU-15',
               prices: [{ currency: 'USD', amount: 19.99 }],
               weight_unit: 'kg'
             )).to be_valid
      expect(Spree::Variant.new(
               product: spree_products(:scarf),
               sku: 'SKU-16',
               prices: [{ currency: 'USD', amount: 19.99 }],
               weight_unit: 'lb'
             )).to be_valid
      expect(Spree::Variant.new(
               product: spree_products(:gloves),
               sku: 'SKU-17',
               prices: [{ currency: 'USD', amount: 19.99 }],
               weight_unit: 'oz'
             )).to be_valid

      expect(Spree::Variant.new(
               product: spree_products(:boots),
               sku: 'SKU-18',
               prices: [{ currency: 'USD', amount: 19.99 }],
               weight_unit: 'mm'
             )).to be_invalid
      expect(Spree::Variant.new(
               product: spree_products(:tee),
               sku: 'SKU-19',
               prices: [{ currency: 'USD', amount: 19.99 }],
               weight_unit: 'ft'
             )).to be_invalid
    end
  end

  context 'after create' do
    without_record_fixtures

    let!(:stock_location) { Spree::StockLocation.create!(name: 'Warehouse', propagate_all_variants: false) }
    let!(:product) do
      Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }]
      )
    end

    it 'propagate to stock items' do
      stock_location.update!(propagate_all_variants: true)

      expect_any_instance_of(Spree::StockLocation).to receive(:propagate_variant)
      Spree::Variant.create!(sku: 'SKU-20', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
    end

    it "does not propagate into another seller's location" do
      seller = Spree::Seller.create!(name: 'Seller 1', store: product.store)
      location = Spree::StockLocation.create!(
        name: 'Location 1',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        store: product.store,
        seller: seller,
        propagate_all_variants: true
      )

      variant = product.variants.create!(sku: 'SELLER-PROPAGATION')

      expect(location.stock_levels.where(variant_id: variant.id)).to be_empty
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
                  stock_location_id: Spree::StockLocation.create!(
                    name: 'Location 2',
                    country_code: 'US',
                    state_code: 'NY',
                    active: true,
                    backorderable_default: true,
                    propagate_all_variants: false
                  ).id,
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
        let(:variant) do
          Spree::Variant.create!(
            sku: 'SKU-21',
            prices: [{ currency: 'USD', amount: 19.99 }],
            product: product,
            track_inventory: true
          )
        end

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
    let!(:variant) { spree_variants(:large_mug) }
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
    let!(:product) { spree_products(:shirt) }

    context 'when not tracking inventory' do
      subject { variant.update!(track_inventory: false) }

      let!(:variant) do
        Spree::Variant.create!(
          sku: 'SKU-22',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product,
          track_inventory: true
        )
      end
      let!(:stock_level) { variant.stock_levels.first.tap { |stock_level| stock_level.set_count_on_hand(110) } }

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

      let!(:variant) do
        Spree::Variant.create!(
          sku: 'SKU-23',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product,
          track_inventory: false
        )
      end
      let!(:stock_level) { variant.stock_levels.first.tap { |stock_level| stock_level.set_count_on_hand(110) } }

      it 'keeps stock items' do
        expect { subject }.not_to change(variant.stock_levels, :count)
      end
    end
  end

  describe 'scope' do
    describe '.available_at_stock_location' do
      let(:store) { Spree::Store.default }
      let(:source) do
        Spree::StockLocation.create!(
          name: 'Location 3',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          store: store,
          propagate_all_variants: false
        )
      end
      let(:elsewhere) do
        Spree::StockLocation.create!(
          name: 'Location 4',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          store: store,
          propagate_all_variants: false
        )
      end
      let(:stocked) { spree_variants(:large_mug) }
      let(:empty) { spree_variants(:large_hoodie) }
      let(:stocked_elsewhere) { spree_variants(:large_jacket) }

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
        let!(:discontinued_variant) { spree_variants(:large_hoodie).tap { |variant| variant.update!(discontinue_on: 1.day.ago) } }

        it { expect(Spree::Variant.not_discontinued).not_to include(discontinued_variant) }
      end

      context 'when not discontinued' do
        let!(:variant_2) { spree_variants(:large_hoodie).tap { |variant| variant.update!(discontinue_on: 1.day.from_now) } }

        it { expect(Spree::Variant.not_discontinued).to include(variant_2) }
      end

      context 'when discontinue_on not present' do
        let!(:variant_2) { spree_variants(:large_hoodie).tap { |variant| variant.update!(discontinue_on: nil) } }

        it { expect(Spree::Variant.not_discontinued).to include(variant_2) }
      end
    end

    describe '.not_deleted' do
      context 'when deleted' do
        let!(:deleted_variant) do
          Spree::Variant.create!(
            product: spree_products(:shirt),
            sku: 'SKU-24',
            prices: [{ currency: 'USD', amount: 19.99 }],
            deleted_at: Time.current
          )
        end

        it { expect(Spree::Variant.not_deleted).not_to include(deleted_variant) }
      end

      context 'when not deleted' do
        let!(:variant_2) do
          Spree::Variant.create!(
            product: spree_products(:shirt),
            sku: 'SKU-25',
            prices: [{ currency: 'USD', amount: 19.99 }],
            deleted_at: nil
          )
        end

        it { expect(Spree::Variant.not_deleted).to include(variant_2) }
      end
    end

    describe '.for_currency_and_available_price_amount' do
      let(:currency) { 'EUR' }

      context 'when price with currency present' do
        context 'when price has amount' do
          let!(:price_1) { Spree::Price.create!(currency: currency, variant: variant, amount: 10) }

          it { expect(Spree::Variant.for_currency_and_available_price_amount(currency)).to include(variant) }
        end

        context 'when price do not have amount' do
          before do
            allow(Spree::Config).to receive(:allow_empty_price_amount).and_return(true)
          end

          let!(:price_1) { Spree::Price.create!(currency: currency, variant: variant, amount: nil) }

          it { expect(Spree::Variant.for_currency_and_available_price_amount(currency)).not_to include(variant) }
        end
      end

      context 'when price with currency not present' do
        let!(:unavailable_currency) { 'INR' }

        context 'when price has amount' do
          let!(:price_1) { Spree::Price.create!(currency: unavailable_currency, variant: variant, amount: 10) }

          it { expect(Spree::Variant.for_currency_and_available_price_amount(currency)).not_to include(variant) }
        end

        context 'when price do not have amount' do
          before do
            allow(Spree::Config).to receive(:allow_empty_price_amount).and_return(true)
          end

          let!(:price_1) { Spree::Price.create!(currency: unavailable_currency, variant: variant, amount: nil) }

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
      let(:product) { spree_products(:shirt).tap { |product| product.update!(name: 'Crewneck Sweater') } }

      context 'with a product whose name reads like a boolean' do
        let!(:true_product) { spree_products(:cap).tap { |product| product.update!(name: 'True Religion Jeans') } }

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
          Spree::OptionType.create!(name: 'spec-color', label: 'Color')
      end
      let(:size_type) do
        Spree::OptionType.find_by(name: 'spec-size') ||
          Spree::OptionType.create!(name: 'spec-size', label: 'Size')
      end
      let(:red) do
        color_type.option_values.find_by(name: 'red') ||
          Spree::OptionValue.create!(option_type: color_type, name: 'red', label: 'Red')
      end
      let(:xl) do
        size_type.option_values.find_by(name: 'xl') ||
          Spree::OptionValue.create!(option_type: size_type, name: 'xl', label: 'XL')
      end
      let!(:red_xl_variant) do
        v = Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, sku: 'SWEATER-RED-XL')
        v.option_values << [red, xl]
        v
      end
      let!(:other_product) { spree_products(:belt).tap { |product| product.update!(name: 'Plain Tee') } }
      let!(:other_variant) do
        Spree::Variant.create!(
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: other_product,
          sku: 'TEE-001'
        )
      end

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
               Spree::OptionValue.create!(option_type: color_type, name: 'blue', label: 'Blue')
        plain_blue = Spree::Variant.create!(
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: other_product,
          sku: 'TEE-002',
          option_values: [blue]
        )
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
        Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, sku: 'JOHNxDOE')
        expect(described_class.search('john_doe').pluck(:sku)).not_to include('JOHNxDOE')
      end
    end

    describe '.active' do
      def variant_priced_in_eur(**attributes)
        Spree::Variant.create!(product: spree_products(:shirt), prices: [{ currency: 'EUR', amount: 10 }], **attributes)
      end

      it 'returns variants that are not discontinued, not deleted and priced in the currency' do
        active = variant_priced_in_eur
        discontinued = variant_priced_in_eur(discontinue_on: 1.day.ago)
        deleted = variant_priced_in_eur.tap(&:destroy)
        unpriced = spree_variants(:large_mug)

        expect(Spree::Variant.active('EUR')).to include(active)
        expect(Spree::Variant.active('EUR')).not_to include(discontinued, deleted, unpriced)
      end
    end
  end

  context 'product has other variants' do
    describe 'option value accessors' do
      before do
        @multi_variant = Spree::Variant.create!(
          sku: 'SKU-30',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: variant.product
        )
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
        option_type = Spree::OptionType.create!(label: 'Option Type 3', name: 'media_type', store: multi_variant.product.store)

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
        foreign = Spree::OptionType.create!(label: 'Option Type 4', name: 'media_type', store: spree_stores(:other))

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

    let!(:variant) { spree_variants(:large_mug) }

    context 'when variant has no stock items' do
      before { Spree::StockLevel.delete_all }

      it { expect(subject).to eq(false) }
    end

    context 'when variant has stock items' do
      let!(:variant2) { spree_variants(:large_hoodie) }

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
      Spree::Price.create!(variant: variant, currency: 'EUR', amount: 33.33)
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
        unpriced = described_class.includes(:prices).find(Spree::Variant.create!(product: spree_products(:shirt)).id)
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
      let(:price_list) { Spree::PriceList.create!(name: 'Price List 1') }

      before do
        Spree::Price.create!(variant: variant, currency: 'GBP', amount: 50.00, price_list: price_list)
      end

      it 'does not return price list price' do
        expect(subject.to_s).to eql '£0.00'
      end

      context 'when base price also exists' do
        before do
          Spree::Price.create!(variant: variant, currency: 'GBP', amount: 25.00)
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
      Spree::Price.create!(variant: variant, currency: currency, amount: 10.00)

      variant.set_price(currency, 30.00)

      expect(variant.prices.where(currency: currency).count).to eq(1)
      expect(variant.prices.find_by(currency: currency).amount).to eq(30.00)
    end

    it 'does not update price list price' do
      price_list = Spree::PriceList.create!(name: 'Price List 2')
      price_list_price = Spree::Price.create!(variant: variant, currency: currency, amount: 50.00, price_list: price_list)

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
        Spree::Price.create!(variant: variant, currency: currency, amount: 10.00)

        variant.set_price(currency, '')

        expect(variant.prices.base_prices.find_by(currency: currency)).to be_nil
      end

      it 'leaves a price list placeholder alone' do
        price_list = Spree::PriceList.create!(name: 'Price List 3')
        placeholder = Spree::Price.create!(variant: variant, currency: currency, amount: nil, price_list: price_list)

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
      before { Spree::Price.create!(variant: variant, currency: currency, amount: 10.00) }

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

    let!(:eur_price) do
      Spree::Price.create!(
        variant: variant,
        currency: 'EUR',
        amount: 100.00,
        compare_at_amount: eur_compare_at_amount
      )
    end
    let!(:gbp_price) do
      Spree::Price.create!(
        variant: variant,
        currency: 'GBP',
        amount: 100.00,
        compare_at_amount: gbp_compare_at_amount
      )
    end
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
      variant.prices << Spree::Price.create!(variant: variant, currency: 'EUR', amount: 33.33)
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
    let(:product) do
      Spree::Product.create!(
        name: 'Product 2',
        sku: 'PRODUCT-2',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        option_types: [option_type, option_type2]
      )
    end
    let(:variant) do
      Spree::Variant.create!(
        sku: 'SKU-31',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        option_values: [option_value, option_value2]
      )
    end
    let!(:option_type2) { Spree::OptionType.create!(label: 'Option Type 5', name: 'material') }
    let!(:option_type) do
      Spree::OptionType.find_by(name: 'size') || Spree::OptionType.create!(
        label: 'Option Type 6',
        name: 'size'
      )
    end
    let(:option_value) { Spree::OptionValue.create!(name: 'medium', label: 'M', option_type: option_type) }
    let(:option_value2) { Spree::OptionValue.create!(name: 'wool', label: 'Wool', option_type: option_type2) }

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
      let(:variant) do
        Spree::Variant.new(
          product: spree_products(:shirt),
          sku: 'SKU-32',
          prices: [{ currency: 'USD', amount: 19.99 }],
          option_values: []
        )
      end

      it 'returns an empty string' do
        expect(options_text).to eql ''
      end
    end

    context 'when the variant has option values' do
      let(:variant) do
        Spree::Variant.new(
          product: spree_products(:shirt),
          sku: 'SKU-7',
          prices: [{ currency: 'USD', amount: 19.99 }],
          option_values: [Spree::OptionValue.create!(name: 'Foo', label: 'Foo',
                                                     option_type: Spree::OptionType.create!(position: 2, name: 'Foo Type', label: 'Foo Type'))]
        )
      end

      it 'returns the options text of the variant' do
        expect(options_text).to eql 'Foo Type: Foo'
      end
    end
  end

  describe 'exchange_name' do
    let!(:no_options_variant) do
      Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-34',
        prices: [{ currency: 'USD', amount: 19.99 }],
        option_values: []
      )
    end
    let!(:variant) do
      Spree::Variant.new(
        product: spree_products(:cap),
        sku: 'SKU-35',
        prices: [{ currency: 'USD', amount: 19.99 }],
        option_values: []
      )
    end

    before do
      variant.option_values << Spree::OptionValue.create!(
        name: 'Foo',
        label: 'Foo',
        option_type: Spree::OptionType.create!(position: 2, name: 'Foo Type', label: 'Foo Type')
      )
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
    let!(:no_options_variant) do
      Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-36',
        prices: [{ currency: 'USD', amount: 19.99 }],
        option_values: []
      )
    end
    let!(:variant) do
      Spree::Variant.new(
        product: spree_products(:cap),
        sku: 'SKU-37',
        prices: [{ currency: 'USD', amount: 19.99 }],
        option_values: []
      )
    end

    before do
      variant.option_values << Spree::OptionValue.create!(
        name: 'Foo',
        label: 'Foo',
        option_type: Spree::OptionType.create!(position: 2, name: 'Foo Type', label: 'Foo Type')
      )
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
      expect(variant.purchasable_in?('EUR', quote: Spree::Price.new(
        variant: spree_variants(:shirt),
        currency: 'EUR',
        amount: 5
      ))).to be true
    end

    it 'is false for a priced variant nobody can buy' do
      variant.stock_levels.update_all(count_on_hand: 0)

      expect(variant.reload.purchasable_in?('USD')).to be false
    end
  end

  describe '.for_option_filters' do
    let(:product) { spree_products(:shirt) }
    let!(:priced) { Spree::Variant.create!(sku: 'SKU-38', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
    let!(:unpriced) { Spree::Variant.create!(sku: 'UNPRICED', product: product) }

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

      let!(:backorderable) do
        Spree::Variant.create!(
          sku: 'SKU-39',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product
        )
      end
      let!(:untracked) do
        Spree::Variant.create!(
          sku: 'SKU-40',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product,
          track_inventory: false
        )
      end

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
      expect(Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-41',
        prices: [{ currency: 'USD', amount: 19.99 }]
      ).total_on_hand).to eql(Float::INFINITY)
    end
  end

  describe '#tax_category' do
    context 'when tax_category is nil' do
      let(:product) do
        Spree::Product.new(
          name: 'Product 3',
          sku: 'PRODUCT-3',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }]
        )
      end
      let(:variant) do
        Spree::Variant.new(
          sku: 'SKU-42',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product,
          tax_category_id: nil
        )
      end

      it 'returns the parent products tax_category' do
        expect(variant.tax_category).to eq(product.tax_category)
      end
    end

    context 'when tax_category is set' do
      let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 1') }
      let(:variant) do
        Spree::Variant.new(
          product: spree_products(:shirt),
          sku: 'SKU-43',
          prices: [{ currency: 'USD', amount: 19.99 }],
          tax_category: tax_category
        )
      end

      it 'returns the tax_category set on itself' do
        expect(variant.tax_category).to eq(tax_category)
      end
    end

    context 'when tax_category belongs to another store' do
      let(:variant) do
        Spree::Variant.new(
          product: spree_products(:shirt),
          sku: 'SKU-2',
          prices: [{ currency: 'USD', amount: 19.99 }],
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 2', store: spree_stores(:other))
        )
      end

      it 'is not valid' do
        expect(variant).not_to be_valid
        expect(variant.errors[:tax_category]).to be_present
      end
    end

    context "when moved to a product in another store with the old store's tax category" do
      let(:variant) do
        spree_variants(:large_mug).tap do |variant|
          variant.update!(tax_category: Spree::TaxCategory.create!(
            name: 'Tax Category 3'
          ))
        end
      end

      it 'is not valid' do
        variant.product = Spree::Product.create!(
          name: 'Product 4',
          sku: 'PRODUCT-4',
          status: 'active',
          prices: [{ currency: 'USD', amount: 19.99 }],
          store: spree_stores(:other)
        )

        expect(variant).not_to be_valid
        expect(variant.errors[:tax_category]).to be_present
      end
    end

    context 'when tax category is deleted' do
      let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 4') }
      let(:variant) do
        Spree::Variant.new(
          product: spree_products(:shirt),
          sku: 'SKU-45',
          prices: [{ currency: 'USD', amount: 19.99 }],
          tax_category: tax_category
        )
      end

      before do
        tax_category.destroy
      end

      it 'returns the parent products tax_category' do
        expect(variant.tax_category).to eq(variant.product.tax_category)
      end
    end

    context 'when tax category is deleted also in product' do
      let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 5') }
      let!(:product) { spree_products(:shirt).tap { |product| product.update!(tax_category: tax_category) } }
      let!(:variant) do
        Spree::Variant.create!(
          sku: 'SKU-46',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product,
          tax_category: tax_category
        )
      end

      context 'with default tax category' do
        let!(:default_tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 6', is_default: true) }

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
      let(:option_value) do
        Spree::OptionValue.create!(
          option_type: Spree::OptionType.create!(name: 'option-type-10', label: 'Option Type 10'),
          name: 'option-value-9',
          label: 'Option Value 9'
        )
      end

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

      expect(Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-47',
        prices: [{ currency: 'USD', amount: 19.99 }]
      ).should_track_inventory?).to eq(false)
    end

    it 'does not track inventory when variant is turned off' do
      stub_store_preferences(track_inventory_levels: true)

      expect(Spree::Variant.new(product: spree_products(:shirt), track_inventory: false).should_track_inventory?).to eq(false)
    end

    it 'tracks inventory when global and variant are on' do
      stub_store_preferences(track_inventory_levels: true)

      expect(Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-48',
        prices: [{ currency: 'USD', amount: 19.99 }]
      ).should_track_inventory?).to eq(true)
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
    let!(:movement) { Spree::StockMovement.create!(quantity: 1, kind: 'received', stock_level: variant.stock_levels.first) }

    it 'builds out collection just fine through stock items' do
      expect(variant.stock_movements.to_a).not_to be_empty
    end
  end

  describe 'in_stock scope' do
    # Everything at the warehouse is out of stock, the shop's lamp and chair are not.
    it 'returns all in stock variants' do
      expect(Spree::Variant.in_stock).to contain_exactly(spree_variants(:lamp), spree_variants(:chair))
    end
  end

  # Cubic meters, converted from the unit the merchant recorded — never the
  # product of the raw columns, which reads inches as centimeters and is out
  # by a factor of sixteen.
  describe '#volume' do
    let(:variant_zero_width) { spree_variants(:large_mug).tap { |variant| variant.update!(width: 0) } }

    it 'is zero if any dimension parameter is zero' do
      expect(variant_zero_width.volume).to eq 0
    end

    it 'reports cubic meters from the recorded unit' do
      variant = spree_variants(:large_hoodie).tap { |variant| variant.update!(width: 100, height: 100, depth: 100, dimensions_unit: 'cm') }

      expect(variant.volume).to eq(BigDecimal('1'))
    end

    it 'reads the same numbers in inches as a larger volume' do
      metric = spree_variants(:large_hoodie).tap { |variant| variant.update!(width: 10, height: 10, depth: 10, dimensions_unit: 'cm') }
      imperial = spree_variants(:large_jacket).tap { |variant| variant.update!(width: 10, height: 10, depth: 10, dimensions_unit: 'in') }

      expect(imperial.volume / metric.volume).to be_within(0.01).of(16.387)
    end
  end

  describe '#dimension' do
    let(:variant) { spree_variants(:large_mug) }

    it 'return the dimension if the dimension parameters are different of zero' do
      dimension_expected = variant.width + variant.depth + variant.height
      expect(variant.dimension).to eq dimension_expected
    end
  end

  describe '#discontinue!' do
    let(:variant) { spree_variants(:large_mug) }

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
    let(:variant_live) do
      Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-49',
        prices: [{ currency: 'USD', amount: 19.99 }]
      )
    end
    let(:variant_discontinued) do
      Spree::Variant.new(
        product: spree_products(:cap),
        sku: 'SKU-50',
        prices: [{ currency: 'USD', amount: 19.99 }],
        discontinue_on: 1.day.ago
      )
    end

    it 'is false' do
      expect(variant_live.discontinued?).to be(false)
    end

    it 'is true' do
      expect(variant_discontinued.discontinued?).to be(true)
    end
  end

  describe '#available?' do
    let(:variant) { spree_variants(:large_mug) }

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
    let!(:variant) { spree_variants(:shirt) }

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
    let!(:order) { spree_orders(:placed) }
    let!(:line_item) { Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: variant) }

    it 'adds error on variant destroy' do
      expect(variant.destroy).to eq false
      expect(variant.errors[:base]).to include I18n.t('activerecord.errors.models.spree/variant.attributes.base.cannot_destroy_if_attached_to_line_items')
    end
  end

  describe '#remove_line_items_from_incomplete_orders' do
    let!(:order) { spree_orders(:empty) }
    let!(:line_item) { Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 2) }
    let!(:line_item_2) { Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 3) }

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
    let(:variant) { spree_variants(:large_mug) }

    context 'when variant has images' do
      let!(:image) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), position: 1, viewable: variant) }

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
    let(:variant) { spree_variants(:large_mug) }

    before { allow(Spree::Deprecation).to receive(:warn) }

    context 'with images pinned to the variant' do
      let!(:image1) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), position: 1, viewable: variant) }
      let!(:image2) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), position: 2, viewable: variant) }

      it 'returns the second image' do
        expect(variant.secondary_image).to eq(image2)
        expect(Spree::Deprecation).to have_received(:warn).with(/Variant#secondary_image is deprecated/)
      end
    end

    context 'with product-level media linked to the variant' do
      let!(:image1) do
        Spree::Media.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          position: 1,
          viewable: variant.product
        )
      end
      let!(:image2) do
        Spree::Media.create!(
          attachment: attachable_fixture('thinking-cat.jpg'),
          position: 2,
          viewable: variant.product
        )
      end

      before { variant.associated_media = [image1, image2] }

      it 'reads the gallery rather than variant-pinned images only' do
        expect(variant.reload.secondary_image).to eq(image2)
      end
    end
  end

  describe '#additional_images' do
    let(:variant) { spree_variants(:large_mug) }
    let!(:image1) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), position: 1, viewable: variant) }
    let!(:image2) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), position: 2, viewable: variant) }
    let!(:image3) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), position: 3, viewable: variant) }

    it 'returns all images except the default' do
      expect(Spree::Deprecation).to receive(:warn).with(/Variant#additional_images is deprecated/)
      expect(variant.additional_images).to eq([image2, image3])
    end
  end

  describe '#has_images?' do
    let(:variant) { spree_variants(:large_mug) }

    context 'when variant has no images' do
      it 'returns false' do
        expect(variant.has_images?).to be false
      end
    end

    context 'when variant has images' do
      let!(:image) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant) }

      it 'returns true' do
        expect(variant.reload.has_images?).to be true
      end
    end

    context 'when images are preloaded' do
      let!(:image) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg'), viewable: variant) }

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
    let(:product) { spree_products(:shirt) }

    describe 'variant_count on product' do
      it 'decrements when a variant is destroyed' do
        variant = Spree::Variant.create!(sku: 'SKU-51', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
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
      let(:new_variant) do
        Spree::Variant.new(
          sku: 'SKU-52',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: variant.product
        )
      end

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
        price = Spree::Price.new(variant: spree_variants(:shirt), currency: 'CAD', amount: 30)
        variant.prices = [price]
        expect(variant.prices).to include(price)
      end
    end
  end

  describe '#stock_levels= (hash array)' do
    let!(:stock_location) do
      Spree::StockLocation.first || Spree::StockLocation.create!(
        name: 'Location 5',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false
      )
    end
    let!(:stock_location_2) do
      Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        name: 'Warehouse 2'
      )
    end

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
      let(:new_variant) do
        Spree::Variant.new(
          sku: 'SKU-53',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: variant.product
        )
      end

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
      variant = spree_variants(:large_mug)

      expect {
        variant.stock_levels = [{ stock_location_id: 'sloc_DoesNotExist', count_on_hand: 4 }]
      }.not_to raise_error
    end

    # The id resolves globally, so without scoping to the product's own store
    # this write sets stock in another store's warehouse.
    it 'does not write stock into a stock location belonging to another store' do
      foreign_location = Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: spree_stores(:other),
        name: 'Foreign warehouse'
      )

      variant.stock_levels = [{ stock_location_id: foreign_location.prefixed_id, count_on_hand: 7 }]

      level = Spree::StockLevel.unscoped.find_by(variant: variant, stock_location: foreign_location)
      expect(level&.count_on_hand).not_to eq(7)
    end

    it 'does not write it through stock_levels_attributes= either' do
      foreign_location = Spree::StockLocation.create!(
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: spree_stores(:other),
        name: 'Foreign warehouse'
      )

      variant.stock_levels_attributes = [{ stock_location_id: foreign_location.prefixed_id, count_on_hand: 7 }]

      level = Spree::StockLevel.unscoped.find_by(variant: variant, stock_location: foreign_location)
      expect(level&.count_on_hand).not_to eq(7)
    end
  end

  describe '#options=' do
    it 'calls set_option_value for each option hash' do
      product = spree_products(:shirt)
      v = Spree::Variant.create!(sku: 'SKU-54', prices: [{ currency: 'USD', amount: 19.99 }], product: product)

      expect(v).to receive(:set_option_value).with('Color', 'Blue', nil)
      v.options = [{ name: 'Color', value: 'Blue' }]
    end

    it 'skips options with blank name or value' do
      product = spree_products(:shirt)
      v = Spree::Variant.create!(sku: 'SKU-55', prices: [{ currency: 'USD', amount: 19.99 }], product: product)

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
    let(:variant) do
      Spree::Variant.new(
        product: spree_products(:shirt),
        sku: 'SKU-56',
        prices: [{ currency: 'USD', amount: 19.99 }]
      )
    end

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
