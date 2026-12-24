require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Customers::AddressesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let(:customer) { spree_customers(:jane) }
  let!(:address) do
    Spree::Address.create!(
      first_name: 'John',
      last_name: 'Doe',
      address1: '1 Lovely Street',
      city: 'New York',
      country_code: 'US',
      state_code: 'NY',
      postal_code: '10118',
      company: 'Company',
      phone: '555-555-0199',
      owner: customer
    )
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    it "does not find another store's customer" do
      get :index, params: { customer_id: Spree.customer_class.create!(
        email: 'customer1@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        store: spree_stores(:other)
      ).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    it 'returns the customer addresses' do
      get :index, params: { customer_id: customer.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['data']).to be_an(Array)
      expect(json_response['data'].map { |a| a['id'] }).to include(address.prefixed_id)
    end

    # Broken object-level authorization: the nested index must enforce the
    # caller's ability on the parent customer. A customer the caller can't view
    # is filtered out of the ability-scoped lookup, so it 404s rather than
    # leaking its existence as a 403.
    context 'with a limited-role admin that cannot read customers' do
      include_context 'API v3 Admin with custom permissions'

      let(:custom_permissions) { %w[read_products] }

      it 'cannot read another customer\'s addresses' do
        get :index, params: { customer_id: customer.prefixed_id }, as: :json

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'POST #create' do
    let(:country) { Spree::Country.by_iso('US') }
    let(:state) { country.states.find { |state| state.abbr == 'NY' } }
    let(:create_params) do
      {
        customer_id: customer.prefixed_id,
        first_name: 'Jane',
        last_name: 'Doe',
        address1: '123 Main St',
        city: 'Brooklyn',
        postal_code: '11201',
        country_code: country.iso,
        state_code: state.abbr,
        phone: '+15551234567'
      }
    end

    it 'creates a new address for the customer' do
      expect { post :create, params: create_params, as: :json }.to change(customer.addresses, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['address1']).to eq('123 Main St')
    end

    it 'ignores the legacy firstname and lastname spellings' do
      post :create, params: create_params.except(:first_name, :last_name).merge(firstname: 'Jane', lastname: 'Doe'), as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']).to include('first_name')
    end

    context 'with is_default_billing flag' do
      it 'sets the customer default billing address' do
        post :create, params: create_params.merge(is_default_billing: true), as: :json

        expect(response).to have_http_status(:created)
        new_id = Spree::Address.find_by_prefix_id(json_response['id']).id
        expect(customer.reload.bill_address_id).to eq(new_id)
      end
    end

    context 'with is_default_shipping flag' do
      it 'sets the customer default shipping address' do
        post :create, params: create_params.merge(is_default_shipping: true), as: :json

        expect(response).to have_http_status(:created)
        new_id = Spree::Address.find_by_prefix_id(json_response['id']).id
        expect(customer.reload.ship_address_id).to eq(new_id)
      end
    end
  end

  describe 'PATCH #update' do
    it 'updates the address' do
      patch :update, params: { customer_id: customer.prefixed_id, id: address.prefixed_id, city: 'NewCity' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(JSON.parse(response.body)['city']).to eq('NewCity')
    end

    it 'rotates the default billing flag' do
      other = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '2 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer
      )
      customer.update!(bill_address_id: other.id)
      target_id = address.id

      patch :update, params: { customer_id: customer.prefixed_id, id: address.prefixed_id, is_default_billing: true }, as: :json

      expect(response).to have_http_status(:ok)
      expect(customer.reload.bill_address_id).to eq(target_id)
    end

    it 'keeps the default billing when the address becomes the default shipping too' do
      other = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '3 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer
      )
      customer.update!(bill_address_id: address.id, ship_address_id: other.id)

      patch :update, params: { customer_id: customer.prefixed_id, id: address.prefixed_id, is_default_shipping: true }, as: :json

      expect(response).to have_http_status(:ok)
      customer.reload
      expect(customer.bill_address_id).to eq(address.id)
      expect(customer.ship_address_id).to eq(address.id)
      expect(json_response).to include('is_default_billing' => true, 'is_default_shipping' => true)
    end

    it 'keeps the default shipping when the address becomes the default billing too' do
      other = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '4 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer
      )
      customer.update!(bill_address_id: other.id, ship_address_id: address.id)

      patch :update, params: { customer_id: customer.prefixed_id, id: address.prefixed_id, is_default_billing: true }, as: :json

      expect(response).to have_http_status(:ok)
      customer.reload
      expect(customer.bill_address_id).to eq(address.id)
      expect(customer.ship_address_id).to eq(address.id)
    end

    it 'releases the default billing when the flag is false' do
      customer.update!(bill_address_id: address.id)

      patch :update, params: { customer_id: customer.prefixed_id, id: address.prefixed_id, is_default_billing: false }, as: :json

      expect(response).to have_http_status(:ok)
      expect(customer.reload.bill_address_id).to be_nil
    end

    context 'when the address is referenced by a completed order' do
      let!(:order) { spree_orders(:placed).tap { |order| order.update!(customer: customer, ship_address: address) } }

      it 'edits a copy instead of mutating the historical order address in place' do
        original_id = address.id
        original_city = address.city

        patch :update, params: {
          customer_id: customer.prefixed_id,
          id: address.prefixed_id,
          first_name: address.first_name,
          last_name: address.last_name,
          address1: address.address1,
          city: 'NewCity',
          postal_code: address.postal_code,
          phone: address.phone,
          country_code: address.country_code,
          state_code: address.state_code
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(json_response['city']).to eq('NewCity')

        # a new address backs the edit; the original is soft-deleted but unchanged
        expect(Spree::Address.find_by_prefix_id(json_response['id']).id).not_to eq(original_id)
        expect(address.reload.city).to eq(original_city)
        expect(address.deleted_at).to be_present

        # the completed order still points at the original, historical address
        expect(order.reload.ship_address_id).to eq(original_id)
        expect(order.ship_address.city).to eq(original_city)
      end
    end
  end

  describe 'DELETE #destroy' do
    it 'destroys the address when not referenced by completed orders' do
      delete :destroy, params: { customer_id: customer.prefixed_id, id: address.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
      expect(Spree::Address.where(id: address.id)).to be_empty
    end

    context 'when the address is referenced by a shipment' do
      let!(:shipment) { spree_fulfillments(:draft).tap { |fulfillment| fulfillment.update!(address: address) } }

      it 'soft-deletes the address, keeping the shipment association intact' do
        expect {
          delete :destroy, params: { customer_id: customer.prefixed_id, id: address.prefixed_id }, as: :json
        }.to change { customer.addresses.count }.by(-1)

        expect(response).to have_http_status(:no_content)
        expect(address.reload.deleted_at).to be_present
        expect(shipment.reload.address).to eq(address)
      end
    end

    context 'when the address is referenced by a completed order' do
      shared_examples 'soft-deletes the referenced address' do |association|
        it 'soft-deletes the address, keeping the order association intact' do
          expect {
            delete :destroy, params: { customer_id: customer.prefixed_id, id: address.prefixed_id }, as: :json
          }.to change { customer.addresses.count }.by(-1)

          expect(response).to have_http_status(:no_content)
          expect(address.reload.deleted_at).to be_present
          expect(order.reload.public_send(association)).to eq(address)
        end
      end

      context 'as the ship address' do
        let!(:order) { spree_orders(:placed).tap { |order| order.update!(customer: customer, ship_address: address) } }

        it_behaves_like 'soft-deletes the referenced address', :ship_address
      end

      context 'as the bill address' do
        let!(:order) { spree_orders(:placed).tap { |order| order.update!(customer: customer, bill_address: address) } }

        it_behaves_like 'soft-deletes the referenced address', :bill_address
      end
    end
  end
end
