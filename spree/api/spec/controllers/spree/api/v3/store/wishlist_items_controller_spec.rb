require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::WishlistItemsController, type: :controller do
  render_views

  include_context 'API v3 Store'

  let(:wishlist) { create(:wishlist, customer: user, store: store) }
  let(:product) { create(:product) }
  let(:variant) { create(:variant, product: product) }
  let!(:wishlist_item) { create(:wishlist_item, wishlist: wishlist, variant: variant) }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
  end

  describe 'POST #create' do
    let(:new_product) { create(:product) }
    let(:new_variant) { create(:variant, product: new_product) }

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
        draft_variant = create(:variant, product: create(:product, status: 'draft'))

        expect {
          post :create, params: { wishlist_id: wishlist.prefixed_id, variant_id: draft_variant.prefixed_id }
        }.not_to change(Spree::WishlistItem, :count)

        expect(response).to have_http_status(:not_found)
      end

      it 'refuses a seller offer awaiting review' do
        seller = create(:seller, :approved, store: store)
        offer = create(:variant, product: new_product, seller: seller, status: 'proposed')

        post :create, params: { wishlist_id: wishlist.prefixed_id, variant_id: offer.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end

      it 'refuses a raw integer id' do
        post :create, params: { wishlist_id: wishlist.prefixed_id, variant_id: new_variant.id }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'error handling' do
      it 'returns not found for other users wishlist' do
        other_user = create(:user)
        other_wishlist = create(:wishlist, customer: other_user, store: store)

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
        other_user = create(:user)
        other_wishlist = create(:wishlist, customer: other_user, store: store)
        other_item = create(:wishlist_item, wishlist: other_wishlist, variant: variant)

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
        other_user = create(:user)
        other_wishlist = create(:wishlist, customer: other_user, store: store)
        other_item = create(:wishlist_item, wishlist: other_wishlist, variant: variant)

        delete :destroy, params: { wishlist_id: other_wishlist.prefixed_id, id: other_item.prefixed_id }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
      end
    end
  end
end
