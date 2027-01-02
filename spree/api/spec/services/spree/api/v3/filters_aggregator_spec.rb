require 'spec_helper'

RSpec.describe Spree::Api::V3::FiltersAggregator do
  use_record_fixtures

  let(:store) { @default_store }
  let(:currency) { 'USD' }
  let(:category) { Spree::Category.create!(name: 'Category 1', channels: [store.default_channel]) }
  let(:child_category) { Spree::Category.create!(parent: category, name: 'Child', channels: [store.default_channel]) }

  let(:option_type) { Spree::OptionType.create!(name: 'size', label: 'Size', filterable: true) }
  let(:option_value_s) { Spree::OptionValue.create!(option_type: option_type, name: 'small', label: 'S') }
  let(:option_value_m) { Spree::OptionValue.create!(option_type: option_type, name: 'medium', label: 'M') }

  # Only the products of this file are for sale.
  before { Spree::Product.where.not(id: [product1.id, product2.id]).update_all(status: 'draft') }

  let!(:product1) do
    spree_products(:shirt).tap { |product| product.update!(status: 'active', categories: [child_category]) }.tap do |p|
      p.option_types << option_type
      create_variant(sku: 'SKU-1', product: p, option_values: [option_value_s])
    end
  end

  let!(:product2) do
    spree_products(:cap).tap { |product| product.update!(status: 'active', categories: [child_category]) }.tap do |p|
      p.option_types << option_type
      create_variant(sku: 'SKU-2', product: p, option_values: [option_value_m])
    end
  end

  let(:scope) { store.products.available(Time.current, currency) }

  subject { described_class.new(scope: scope, currency: currency, category: category) }

  describe '#call' do
    let(:result) { subject.call }

    it 'returns the filters, the sort options and the total count', :aggregate_failures do
      expect(result[:filters]).to be_an(Array)
      expect(result[:total_count]).to eq(2)

      sort_ids = result[:sort_options].pluck(:id)
      expect(sort_ids).to eq(%w[manual best_selling price -price -available_on available_on name -name])
    end

    describe 'default sort' do
      def default_sort_for(sort_order)
        described_class.new(scope: scope, currency: currency, sort_order: sort_order).call[:default_sort]
      end

      it 'converts an ascending sort_order to a field name' do
        expect(default_sort_for('price asc')).to eq('price')
      end

      it 'converts a descending sort_order to a -field' do
        expect(default_sort_for('available_on desc')).to eq('-available_on')
      end

      it 'passes a directionless sort_order through unchanged' do
        expect(default_sort_for('best_selling')).to eq('best_selling')
      end

      it 'defaults to manual with no sort_order' do
        expect(default_sort_for(nil)).to eq('manual')
      end

      it "ignores the category's own sort_order (category does not drive default_sort in 6.0)" do
        category.update!(sort_order: 'price asc')
        aggregator = described_class.new(scope: scope, currency: currency, category: category)
        expect(aggregator.call[:default_sort]).to eq('manual')
      end
    end

    describe 'price and availability filters' do
      it 'includes the price range and the stock options', :aggregate_failures do
        price_filter = result[:filters].find { |f| f[:type] == 'price_range' }

        expect(price_filter).to be_present
        expect(price_filter[:min]).to be_a(Numeric)
        expect(price_filter[:max]).to be_a(Numeric)
        expect(price_filter[:currency]).to eq(currency)

        availability_filter = result[:filters].find { |f| f[:type] == 'availability' }

        expect(availability_filter).to be_present
        expect(availability_filter[:options].pluck(:id)).to contain_exactly('in_stock', 'out_of_stock')
      end

      # The range is public; a price list's rows belong to its own audience.
      it 'leaves price-list prices out of the range' do
        price_list = Spree::PriceList.create!(name: 'Price List 1', store: store)
        Spree::Price.create!(variant: product1.default_variant, price_list: price_list, amount: 0.5, currency: currency)
        Spree::Price.create!(variant: product2.default_variant, price_list: price_list, amount: 9_999, currency: currency)

        price_filter = result[:filters].find { |f| f[:type] == 'price_range' }

        expect(price_filter[:min]).to be > 0.5
        expect(price_filter[:max]).to be < 9_999
      end
    end

    describe 'option type filters' do
      it 'includes filterable option types with their label and kind', :aggregate_failures do
        size_filter = result[:filters].find { |f| f[:name] == 'size' }

        expect(size_filter).to be_present
        expect(size_filter[:type]).to eq('option')
        expect(size_filter[:label]).to eq('Size')
        expect(size_filter[:kind]).to eq('dropdown')
      end

      it 'includes option values with their counts and swatch fields', :aggregate_failures do
        size_filter = result[:filters].find { |f| f[:name] == 'size' }
        options = size_filter[:options]

        expect(options.map { |o| o[:label] }).to contain_exactly('S', 'M')

        s_option = options.find { |o| o[:label] == 'S' }
        expect(s_option[:count]).to eq(1)

        expect(s_option).to have_key(:color_code)
        expect(s_option).to have_key(:image_url)
        expect(s_option[:color_code]).to be_nil
        expect(s_option[:image_url]).to be_nil
      end

      context 'when counting only the variants a shopper can buy' do
        subject { described_class.new(scope: scope, currency: currency, variants: Spree::Variant.for_option_filters(currency)) }

        before { product1.variants.detect { |variant| variant.option_values.include?(option_value_s) }.prices.delete_all }

        it 'leaves out a value only an unpriced variant carries' do
          size_filter = result[:filters].find { |f| f[:name] == 'size' }

          expect(size_filter[:options].map { |o| o[:label] }).to contain_exactly('M')
        end
      end

      context 'with color swatch option type' do
        let(:color_type) { Spree::OptionType.create!(name: 'color', label: 'Color', kind: 'color_swatch', filterable: true) }
        let(:red) { Spree::OptionValue.create!(option_type: color_type, name: 'red', label: 'Red', color_code: '#FF0000') }

        let!(:red_product) do
          spree_products(:belt).tap { |product| product.update!(status: 'active') }.tap do |p|
            p.option_types << color_type
            create_variant(sku: 'SKU-3', product: p, option_values: [red])
          end
        end

        it 'returns the swatch kind and the color code of each value', :aggregate_failures do
          color_filter = result[:filters].find { |f| f[:name] == 'color' }
          expect(color_filter[:kind]).to eq('color_swatch')

          red_option = color_filter[:options].find { |o| o[:name] == 'red' }
          expect(red_option[:color_code]).to eq('#FF0000')
        end
      end

      it 'excludes option types with no values in scope' do
        empty_option_type = Spree::OptionType.create!(name: 'material', label: 'Material', filterable: true)
        Spree::OptionValue.create!(label: 'Option Value 4', option_type: empty_option_type, name: 'cotton')

        material_filter = result[:filters].find { |f| f[:name] == 'material' }
        expect(material_filter).to be_nil
      end
    end

    describe 'option value translations' do
      before do
        # Create translations directly to avoid Mobility's column writer side effects
        Spree::OptionValue::Translation.create!(spree_option_value_id: option_value_s.id, locale: 'pl', label: 'Mały')
        Spree::OptionValue::Translation.create!(spree_option_value_id: option_value_m.id, locale: 'pl', label: 'Średni')
        Spree::OptionType::Translation.create!(spree_option_type_id: option_type.id, locale: 'pl', label: 'Rozmiar')
      end

      context 'with default locale' do
        it 'returns English labels for the option type and its values', :aggregate_failures do
          size_filter = result[:filters].find { |f| f[:name] == 'size' }
          labels = size_filter[:options].map { |o| o[:label] }

          expect(size_filter[:label]).to eq('Size')
          expect(labels).to contain_exactly('S', 'M')
        end
      end

      context 'with non-default locale' do
        it 'returns translated labels for the option type and its values', :aggregate_failures do
          I18n.locale = :pl
          Spree::Current.locale = 'pl'

          size_filter = result[:filters].find { |f| f[:name] == 'size' }
          labels = size_filter[:options].map { |o| o[:label] }

          expect(size_filter[:label]).to eq('Rozmiar')
          expect(labels).to contain_exactly('Mały', 'Średni')
        end
      end

      context 'with non-default locale and partial translations' do
        before do
          Spree::OptionValue::Translation.where(spree_option_value_id: option_value_m.id, locale: 'pl').delete_all
        end

        it 'falls back to English column value for untranslated option values' do
          I18n.locale = :pl
          Spree::Current.locale = 'pl'

          size_filter = result[:filters].find { |f| f[:name] == 'size' }
          s_option = size_filter[:options].find { |o| o[:name] == 'small' }
          m_option = size_filter[:options].find { |o| o[:name] == 'medium' }

          expect(s_option[:label]).to eq('Mały')
          expect(m_option[:label]).to eq('M')
        end
      end
    end

    describe 'disjunctive option facet counts' do
      let(:color_type) { Spree::OptionType.create!(name: 'color', label: 'Color', filterable: true) }
      let(:blue) { Spree::OptionValue.create!(option_type: color_type, name: 'blue', label: 'Blue') }
      let(:red) { Spree::OptionValue.create!(option_type: color_type, name: 'red', label: 'Red') }

      let!(:blue_product) do
        spree_products(:belt).tap { |product| product.update!(status: 'active', categories: [child_category]) }.tap do |p|
          p.option_types << color_type << option_type
          create_variant(sku: 'SKU-4', product: p, option_values: [blue, option_value_s])
        end
      end

      let!(:red_product) do
        spree_products(:scarf).tap { |product| product.update!(status: 'active', categories: [child_category]) }.tap do |p|
          p.option_types << color_type << option_type
          create_variant(sku: 'SKU-5', product: p, option_values: [red, option_value_m])
        end
      end

      it 'ignores the chosen Color when counting colors but applies it when counting sizes', :aggregate_failures do
        filtered_scope = scope.with_option_value_ids([blue.prefixed_id])
        aggregator = described_class.new(
          scope: filtered_scope,
          currency: currency,
          category: nil,
          option_value_ids: [blue.prefixed_id],
          scope_before_options: scope
        )
        result = aggregator.call

        # Filter by Blue — Red's count should reflect products with Red (not Blue AND Red)
        color_filter = result[:filters].find { |f| f[:name] == 'color' }
        red_option = color_filter[:options].find { |o| o[:name] == 'red' }

        # Red count should be 1 (the red_product), not 0
        expect(red_option[:count]).to eq(1)

        # Filter by Blue — Size counts should only reflect Blue products
        size_filter = result[:filters].find { |f| f[:name] == 'size' }
        s_option = size_filter[:options].find { |o| o[:name] == 'small' }
        m_option = size_filter[:options].find { |o| o[:name] == 'medium' }

        # S count = 1 (blue_product has Blue+S), M count should be 0 (only red_product has M)
        expect(s_option[:count]).to eq(1)
        expect(m_option).to be_nil # M is not in scope (no Blue+M product)
      end
    end

    describe 'category filter' do
      it 'includes child categories with their product counts when category is provided', :aggregate_failures do
        category_filter = result[:filters].find { |f| f[:type] == 'category' }

        expect(category_filter).to be_present
        expect(category_filter[:options].map { |t| t[:name] }).to include('Child')

        child_option = category_filter[:options].find { |t| t[:name] == 'Child' }
        expect(child_option[:count]).to eq(2)
      end

      it 'does not include category filter when no category provided' do
        aggregator = described_class.new(scope: scope, currency: currency, category: nil)
        category_filter = aggregator.call[:filters].find { |f| f[:type] == 'category' }

        expect(category_filter).to be_nil
      end
    end
  end
end
