require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::VariantsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:product) { spree_products(:shirt) }
  let!(:variant) { Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, params: { limit: 100 }, as: :json }

    it 'returns variants' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].map { |v| v['id'] }).to include(variant.prefixed_id)
    end

    # The variant picker asks for only the three fields it renders, which
    # keeps the autocomplete's payload to what it displays.
    it 'returns only the requested fields, plus id' do
      get :index, params: { fields: 'product_name,sku,options_text' }, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row.keys).to match_array(%w[id product_name sku options_text])
    end

    # The controller's `scope_includes` only applies if `scope` chains onto
    # the base rather than rebuilding the relation. When it does not, prices
    # and stock are read once per listed variant and nothing fails — so the
    # guard is that the cost does not grow with the number of rows.
    it 'reads prices and stock once, not once per variant' do
      rows = []
      counts = [0, 3].map do |extra_variants|
        if extra_variants.positive?
          Array.new(extra_variants) do
            Spree::Variant.create!(sku: "SKU-#{SecureRandom.hex(3)}", prices: [{ currency: 'USD', amount: 19.99 }], product: product)
          end
        end

        stock_and_price = 0
        subscription = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
          next if payload[:cached]
          next unless payload[:name].to_s.match?(/Price|StockLevel|StockReservation/)

          stock_and_price += 1
        end
        begin
          get :index, params: { limit: 100 }, as: :json
        ensure
          # A leaked subscriber would keep counting into later examples.
          ActiveSupport::Notifications.unsubscribe(subscription)
        end

        expect(response).to have_http_status(:ok)
        rows << json_response['data'].size
        stock_and_price
      end

      # The second request really did list more variants — otherwise equal
      # query counts would prove nothing.
      expect(rows.last).to eq(rows.first + 3)
      expect(counts.last).to eq(counts.first)
    end

    it 'includes the default variant' do
      subject
      returned_ids = json_response['data'].map { |v| v['id'] }
      expect(returned_ids).to include(product.default_variant.prefixed_id)
    end

    it 'returns pagination metadata' do
      subject
      expect(json_response['meta']).to include('page', 'limit', 'count', 'pages')
    end

    context 'with search query' do
      let!(:searchable_variant) do
        Spree::Variant.create!(
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: product,
          sku: 'UNIQUE-SKU-12345'
        )
      end

      it 'filters variants by SKU' do
        get :index, params: { q: { search: 'UNIQUE-SKU' } }, as: :json

        expect(response).to have_http_status(:ok)
        ids = json_response['data'].map { |v| v['id'] }
        expect(ids).to include(searchable_variant.prefixed_id)
      end

      it 'filters variants by product name' do
        get :index, params: { q: { search: product.name[0..4] } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data'].length).to be >= 1
      end

      it 'returns empty when search has no matches' do
        get :index, params: { q: { search: 'xqzwkj999' } }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['data']).to eq([])
      end
    end

    context "with a draft order's sales context" do
      let(:wholesale_channel) { Spree::Channel.create!(name: 'Channel 1', code: 'channel-1', store: store) }
      let!(:wholesale_product) do
        spree_products(:cap).tap { |p| Spree::ProductPublication.create!(product: p, channel: wholesale_channel) }
      end

      it 'lists only products published on the channel' do
        get :index, params: { channel_id: wholesale_channel.prefixed_id, limit: 100 }, as: :json

        product_ids = json_response['data'].map { |v| v['product_id'] }
        expect(product_ids).to include(wholesale_product.prefixed_id)
        expect(product_ids).not_to include(product.prefixed_id)
      end

      context 'and a market' do
        let(:market) do
          Spree::Market.create!(
            countries: [Spree::Country.by_iso('FR')],
            name: 'Europe',
            currency: 'EUR',
            default_locale: 'de',
            tax_inclusive: true,
            store: store
          )
        end
        let!(:dollar_only_product) do
          spree_products(:belt).tap do |dollar_product|
            Spree::ProductPublication.create!(product: dollar_product, channel: wholesale_channel)
          end
        end

        before { wholesale_product.default_variant.set_price('EUR', 20) }

        it "prices in the market's currency and skips products without a price in it" do
          get :index, params: { channel_id: wholesale_channel.prefixed_id, market_id: market.prefixed_id }, as: :json

          rows = json_response['data']
          expect(rows.map { |v| v['product_id'] }).to eq([wholesale_product.prefixed_id])
          expect(rows.first['price']['currency']).to eq('EUR')
        end

        it 'offers a product priced in the currency only by a price list' do
          price_list = Spree::PriceList.create!(name: 'Price List 1', status: 'active', store: store)
          Spree::Price.create!(variant: dollar_only_product.default_variant, currency: 'EUR', amount: 15, price_list: price_list)

          get :index, params: { channel_id: wholesale_channel.prefixed_id, market_id: market.prefixed_id }, as: :json

          expect(json_response['data'].map { |v| v['product_id'] }).to include(dollar_only_product.prefixed_id)
        end

        it 'narrows to variants priced in a currency given on its own' do
          market
          get :index, params: { currency: 'EUR', limit: 100 }, as: :json

          product_ids = json_response['data'].map { |v| v['product_id'] }
          expect(product_ids).not_to include(product.prefixed_id)
        end

        it 'refuses an order combined with other sales context fields' do
          order = spree_orders(:empty).tap { |order| order.update_columns(market_id: market.id, currency: 'EUR') }
          get :index, params: { order_id: order.prefixed_id, currency: 'USD' }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
        end

        it "refuses a currency other than the market's" do
          get :index, params: { market_id: market.prefixed_id, currency: 'USD' }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
        end

        it 'reads the context from a draft order' do
          order = spree_orders(:empty)
          order.update_columns(market_id: market.id, currency: 'EUR', channel_id: wholesale_channel.id)

          get :index, params: { order_id: order.prefixed_id }, as: :json

          rows = json_response['data']
          expect(rows.map { |v| v['product_id'] }).to eq([wholesale_product.prefixed_id])
          expect(rows.first['price']['currency']).to eq('EUR')
        end
      end

      context 'with a key that holds products but not customers' do
        let(:products_key) do
          Spree::ApiKey.create!(
            name: 'API key 1',
            server_side: false,
            key_type: 'secret',
            store: store,
            scopes: ['read_products']
          )
        end
        let(:headers) { { 'x-spree-api-key' => products_key.plaintext_token } }

        it 'refuses to price for a customer' do
          customer = spree_customers(:jane)
          get :index, params: { channel_id: wholesale_channel.prefixed_id, customer_id: customer.prefixed_id },
                      as: :json

          expect(response).to have_http_status(:forbidden)
        end
      end

      it 'refuses a channel from another store' do
        foreign_channel = Spree::Channel.create!(name: 'Channel 2', code: 'channel-2', store: spree_stores(:other))
        get :index, params: { channel_id: foreign_channel.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'without authentication' do
      let(:headers) { {} }

      it 'returns unauthorized' do
        subject
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'GET #show' do
    subject { get :show, params: { id: variant.prefixed_id }, as: :json }

    it 'returns the variant' do
      subject
      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(variant.prefixed_id)
      expect(json_response['sku']).to eq(variant.sku)
    end

    context 'with non-existent variant' do
      it 'returns 404' do
        get :show, params: { id: 'variant_nonexistent' }, as: :json
        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
