require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Carts::TaxIdentifiersController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let!(:cart) { spree_carts(:empty).tap { |cart| cart.update!(customer: user) } }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
  end

  describe 'GET #show' do
    # A company's registration is read through the cart that names it, so the
    # read has to stop when the buyer's standing over the company does.
    context 'when the cart names a company' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
      let(:membership) { Spree::CompanyMembership.create!(company: company, customer: user) }
      let!(:registration) { Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000016', owner: company) }

      before do
        membership
        cart.update!(company: company)
      end

      it "returns the company's registration to a member" do
        get :show, params: { cart_id: cart.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['value']).to eq(registration.value)
      end

      it 'returns nothing once the buyer is removed from the company' do
        membership.destroy!

        get :show, params: { cart_id: cart.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  # Tax follows the registration, so changing it re-costs the cart. While a
  # checkout holds the cart its totals are with the payment provider.
  describe 'writes while a checkout holds the cart' do
    let!(:override) { Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000024', owner: cart) }

    before { cart.update_columns(completing_at: Time.current) }

    it 'refuses to replace the registration' do
      put :update, params: { cart_id: cart.prefixed_id, kind: 'eu_vat', value: TaxIdentifierValidatorHelpers.eu_vat_number(999) }

      expect(response).to have_http_status(:conflict)
      expect(json_response['error']['code']).to eq('completion_in_progress')
      expect(override.reload.value).not_to eq(TaxIdentifierValidatorHelpers.eu_vat_number(999))
    end

    it 'refuses to clear it' do
      delete :destroy, params: { cart_id: cart.prefixed_id }

      expect(response).to have_http_status(:conflict)
      expect(Spree::TaxIdentifier.exists?(override.id)).to be(true)
    end
  end
end
