require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::WishlistItemsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:wishlist) { Spree::Wishlist.create!(name: 'Wishlist 1', customer: user, store: store) }
  let(:product) { spree_products(:shirt) }
  let(:variant) { Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
  let!(:wishlist_item) { Spree::WishlistItem.create!(wishlist: wishlist, variant: variant) }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
  end

  describe 'POST #create' do
    let(:new_product) { spree_products(:cap) }
    let(:new_variant) { Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: new_product) }

    it 'adds item to wishlist' do
      expect {
        post :create, params: { wishlist_id: wishlist.prefixed_id, variant_id: new_variant.prefixed_id, quantity: 3 }
      }.to change(Spree::WishlistItem, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['variant_id']).to eq(new_variant.prefixed_id)
      expect(json_response['product_id']).to eq(new_product.prefixed_id)
      expect(json_response['quantity']).to eq(3)
    end

    context 'validation errors' do
      it 'returns errors for missing variant_id' do
        post :create, params: { wishlist_id: wishlist.prefixed_id, quantity: 1 }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['message']).to be_present
      end

      it 'returns not found for an unknown variant_id' do
        post :create, params: { wishlist_id: wishlist.prefixed_id, variant_id: 0, quantity: 1 }

        expect(response).to have_http_status(:not_found)
      end
    end

    # The item renders its variant and product, so a variant the listing
    # would not show must read as missing.
    context 'with a variant the buyer cannot see' do
      it 'refuses a draft product' do
        draft_variant = Spree::Variant.create!(
          sku: 'SKU-3',
          prices: [{ currency: 'USD', amount: 19.99 }],
          product: spree_products(:belt).tap { |product| product.update!(status: 'draft') }
        )

        expect {
          post :create, params: { wishlist_id: wishlist.prefixed_id, variant_id: draft_variant.prefixed_id }
        }.not_to change(Spree::WishlistItem, :count)

        expect(response).to have_http_status(:not_found)
      end

      it 'refuses a raw integer id' do
        post :create, params: { wishlist_id: wishlist.prefixed_id, variant_id: new_variant.id }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'error handling' do
      it 'returns not found for other users wishlist' do
        other_user = spree_customers(:jane)
        other_wishlist = Spree::Wishlist.create!(name: 'Wishlist 2', customer: other_user, store: store)

        post :create, params: { wishlist_id: other_wishlist.prefixed_id, variant_id: new_variant.prefixed_id, quantity: 1 }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
        expect(json_response['error']['message']).to be_present
      end

      it 'returns not found for non-existent wishlist' do
        post :create, params: { wishlist_id: 0, variant_id: new_variant.prefixed_id, quantity: 1 }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
      end
    end

    context 'without authentication' do
      before { request.headers['Authorization'] = nil }

      it 'returns unauthorized' do
        post :create, params: { wishlist_id: wishlist.prefixed_id, variant_id: new_variant.prefixed_id, quantity: 1 }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('authentication_required')
        expect(json_response['error']['message']).to be_present
      end
    end
  end

  describe 'PATCH #update' do
    it 'updates wishlist item quantity' do
      patch :update, params: { wishlist_id: wishlist.prefixed_id, id: wishlist_item.prefixed_id, quantity: 5 }

      expect(response).to have_http_status(:ok)
      expect(wishlist_item.reload.quantity).to eq(5)
    end

    context 'validation errors' do
      it 'returns errors for invalid quantity' do
        patch :update, params: { wishlist_id: wishlist.prefixed_id, id: wishlist_item.prefixed_id, quantity: 0 }

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['code']).to eq('validation_error')
        expect(json_response['error']['details']['quantity']).to be_present
      end
    end

    context 'error handling' do
      it 'returns not found for non-existent item' do
        patch :update, params: { wishlist_id: wishlist.prefixed_id, id: 0, quantity: 5 }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
        expect(json_response['error']['message']).to be_present
      end

      it 'returns not found for item in other users wishlist' do
        other_user = spree_customers(:jane)
        other_wishlist = Spree::Wishlist.create!(name: 'Wishlist 3', customer: other_user, store: store)
        other_item = Spree::WishlistItem.create!(wishlist: other_wishlist, variant: variant)

        patch :update, params: { wishlist_id: other_wishlist.prefixed_id, id: other_item.prefixed_id, quantity: 5 }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
      end
    end
  end

  describe 'DELETE #destroy' do
    it 'removes item from wishlist' do
      expect {
        delete :destroy, params: { wishlist_id: wishlist.prefixed_id, id: wishlist_item.prefixed_id }
      }.to change(Spree::WishlistItem, :count).by(-1)

      expect(response).to have_http_status(:no_content)
    end

    context 'error handling' do
      it 'returns not found for non-existent item' do
        delete :destroy, params: { wishlist_id: wishlist.prefixed_id, id: 0 }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
        expect(json_response['error']['message']).to be_present
      end

      it 'returns not found for item in other users wishlist' do
        other_user = spree_customers(:jane)
        other_wishlist = Spree::Wishlist.create!(name: 'Wishlist 4', customer: other_user, store: store)
        other_item = Spree::WishlistItem.create!(wishlist: other_wishlist, variant: variant)

        delete :destroy, params: { wishlist_id: other_wishlist.prefixed_id, id: other_item.prefixed_id }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
      end
    end
  end
end
