require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::ProductsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:product) { spree_products(:shirt).tap { |product| product.update!(status: 'active') } }
  let!(:product2) { spree_products(:cap).tap { |product| product.update!(status: 'active') } }
  let!(:pos_channel) { Spree::Channel.create!(store: store, code: 'pos', name: 'POS') }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  describe 'Spree::Api::V3::HttpCaching' do
    describe 'Vary headers' do
      context 'for guest users' do
        it 'sets Vary header for CDN caching' do
          get :index

          expect(response.headers['Vary']).to eq(
            'Accept, X-Spree-Api-Key, Authorization, X-Spree-Country, X-Spree-Currency, X-Spree-Locale, X-Spree-Channel'
          )
        end

        # Every header that changes the body must be in Vary, or a shared
        # cache serves one market's/store's/customer's response to another.
        %w[
          X-Spree-Country X-Spree-Currency X-Spree-Locale X-Spree-Channel X-Spree-Api-Key Authorization
        ].each do |header|
          it "varies on #{header}" do
            get :index

            vary = response.headers['Vary'].split(',').map { |h| h.strip.downcase }
            expect(vary).to include(header.downcase)
          end
        end

        it 'sets Vary on show responses too' do
          get :show, params: { id: product.prefixed_id }

          expect(response.headers['Vary']).to include('X-Spree-Country')
        end
      end

      context 'for authenticated users' do
        before do
          request.headers['Authorization'] = "Bearer #{jwt_token}"
        end

        it 'sets Cache-Control to private, no-store' do
          get :index

          expect(response.headers['Cache-Control']).to include('private')
          expect(response.headers['Cache-Control']).to include('no-store')
        end

        # Rails varies every negotiated response on Accept and X-Requested-With on its own.
        it 'adds none of the guest cache headers to Vary' do
          get :index

          vary = response.headers['Vary'].to_s.split(',').map { |h| h.strip.downcase }
          guest_headers = Spree::Api::V3::HttpCaching::VARY_HEADERS - %w[Accept]
          expect(vary).not_to include(*guest_headers.map(&:downcase))
        end
      end
    end

    describe '#cache_collection' do
      context 'for guest users' do
        it 'sets ETag header' do
          get :index

          expect(response.headers['ETag']).to be_present
        end

        it 'sets Cache-Control with public and max-age' do
          get :index

          expect(response.headers['Cache-Control']).to include('public')
          expect(response.headers['Cache-Control']).to include('max-age=300')
        end

        it 'sets stale-while-revalidate' do
          get :index

          expect(response.headers['Cache-Control']).to include('stale-while-revalidate=30')
        end

        it 'returns 200 when ETag does not match' do
          request.headers['If-None-Match'] = '"stale-etag"'
          get :index

          expect(response).to have_http_status(:ok)
        end

        it 'returns 304 Not Modified when the collection has not changed' do
          get :index
          etag = response.headers['ETag']

          request.headers['If-None-Match'] = etag
          get :index

          expect(response).to have_http_status(:not_modified)
        end

        it 'changes ETag when a product is updated' do
          get :index
          original_etag = response.headers['ETag']

          travel(1.minute) do
            product.update!(name: 'Updated Product Name')

            get :index
            new_etag = response.headers['ETag']

            expect(new_etag).not_to eq(original_etag)
          end
        end

        it 'changes ETag when a product is added' do
          get :index
          original_etag = response.headers['ETag']

          Spree::Product.create!(name: 'New arrival', status: 'active', prices: [{ currency: 'USD', amount: 19.99 }], store: store).
            publications.find_or_create_by!(channel: store.default_channel)

          get :index
          new_etag = response.headers['ETag']

          expect(new_etag).not_to eq(original_etag)
        end

        it 'changes ETag when query params change' do
          get :index
          original_etag = response.headers['ETag']

          get :index, params: { q: { name_cont: 'test' } }
          filtered_etag = response.headers['ETag']

          expect(filtered_etag).not_to eq(original_etag)
        end

        it 'changes ETag when page changes' do
          get :index, params: { page: 1, limit: 1 }
          page1_etag = response.headers['ETag']

          get :index, params: { page: 2, limit: 1 }
          page2_etag = response.headers['ETag']

          expect(page2_etag).not_to eq(page1_etag)
        end

        it 'changes ETag when currency changes' do
          get :index
          original_etag = response.headers['ETag']

          request.headers['x-spree-currency'] = 'EUR'
          get :index
          eur_etag = response.headers['ETag']

          expect(eur_etag).not_to eq(original_etag)
        end

        # Two markets sharing a currency and locale — the market (tax display,
        # availability) is the only dimension that differs.
        context 'when the country resolves a different market' do
          let!(:germany) { Spree::Country.by_iso('DE') }
          let!(:de_market) do
            Spree::Market.create!(
              name: 'Market 1',
              store: store,
              currency: store.default_currency,
              default_locale: store.default_locale,
              tax_inclusive: true,
              countries: [germany]
            )
          end

          it 'changes ETag when the resolved market changes' do
            get :index
            default_etag = response.headers['ETag']

            request.headers['x-spree-country'] = 'DE'
            get :index

            expect(response.headers['ETag']).not_to eq(default_etag)
          end
        end

        # Publish the same products on both channels so the identical collection
        # is served either way — isolating the channel as the sole cache
        # dimension that differs (guards against a shared CDN cross-serving).
        context 'when the same products are visible on two channels' do
          before { pos_channel.add_products([product.id, product2.id]) }

          it 'changes ETag when the resolved channel changes' do
            get :index
            default_channel_etag = response.headers['ETag']

            request.headers['x-spree-channel'] = 'pos'
            get :index
            pos_channel_etag = response.headers['ETag']

            expect(pos_channel_etag).not_to eq(default_channel_etag)
          end

          it 'does not serve a 304 across channels for the same fresh ETag' do
            get :index
            default_channel_etag = response.headers['ETag']

            request.headers['x-spree-channel'] = 'pos'
            request.headers['If-None-Match'] = default_channel_etag
            get :index

            expect(response).to have_http_status(:ok)
          end
        end
      end

      context 'for authenticated users' do
        before do
          request.headers['Authorization'] = "Bearer #{jwt_token}"
        end

        it 'does not set ETag header' do
          get :index

          expect(response.headers['ETag']).to be_nil
        end

        it 'does not return 304' do
          get :index

          expect(response).to have_http_status(:ok)
        end
      end
    end

    describe '#cache_resource' do
      context 'for guest users' do
        it 'sets ETag header' do
          get :show, params: { id: product.prefixed_id }

          expect(response.headers['ETag']).to be_present
        end

        it 'sets Cache-Control with public' do
          get :show, params: { id: product.prefixed_id }

          expect(response.headers['Cache-Control']).to include('public')
        end

        it 'returns 304 Not Modified when resource has not changed' do
          get :show, params: { id: product.prefixed_id }
          etag = response.headers['ETag']

          request.headers['If-None-Match'] = etag
          get :show, params: { id: product.prefixed_id }

          expect(response).to have_http_status(:not_modified)
        end

        it 'returns 200 when resource has changed' do
          get :show, params: { id: product.prefixed_id }
          etag = response.headers['ETag']

          product.update!(name: 'Updated Name')

          request.headers['If-None-Match'] = etag
          get :show, params: { id: product.prefixed_id }

          expect(response).to have_http_status(:ok)
        end

        # Publish the same product on both channels so it resolves either way —
        # isolating the channel as the sole cache dimension that differs.
        context 'when the product is visible on two channels' do
          before { pos_channel.add_products([product.id]) }

          it 'changes ETag when the resolved channel changes' do
            get :show, params: { id: product.prefixed_id }
            default_channel_etag = response.headers['ETag']

            request.headers['x-spree-channel'] = 'pos'
            get :show, params: { id: product.prefixed_id }
            pos_channel_etag = response.headers['ETag']

            expect(pos_channel_etag).not_to eq(default_channel_etag)
          end

          it 'does not serve a 304 across channels for the same fresh ETag' do
            get :show, params: { id: product.prefixed_id }
            default_channel_etag = response.headers['ETag']

            request.headers['x-spree-channel'] = 'pos'
            request.headers['If-None-Match'] = default_channel_etag
            get :show, params: { id: product.prefixed_id }

            expect(response).to have_http_status(:ok)
          end
        end
      end

      context 'for authenticated users' do
        before do
          request.headers['Authorization'] = "Bearer #{jwt_token}"
        end

        it 'does not set ETag header' do
          get :show, params: { id: product.prefixed_id }

          expect(response.headers['ETag']).to be_nil
        end

        it 'sets Cache-Control to private, no-store' do
          get :show, params: { id: product.prefixed_id }

          expect(response.headers['Cache-Control']).to include('private')
          expect(response.headers['Cache-Control']).to include('no-store')
        end
      end
    end
  end
end
