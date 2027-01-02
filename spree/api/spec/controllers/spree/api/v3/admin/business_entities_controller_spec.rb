require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::BusinessEntitiesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  # A store's first entity is its default.
  let!(:default_entity) do
    Spree::BusinessEntity.create!(
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store,
      name: 'Northwind Inc'
    )
  end
  let!(:entity) do
    Spree::BusinessEntity.create!(
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '2 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store,
      name: 'Northwind GmbH'
    ).tap { |record| record.set_external_id('avalara', 'NORTHWINDDE') }
  end

  before { request.headers.merge!(headers) }

  describe 'GET #index' do
    subject { get :index, as: :json }

    it_behaves_like 'a list without N+1 queries'

    it 'renders the id each tax or accounting system knows the company by' do
      subject

      references = json_response['data'].to_h { |row| [row['name'], row['external_references']] }
      expect(references).to eq('Northwind Inc' => {}, 'Northwind GmbH' => { 'avalara' => 'NORTHWINDDE' })
    end
  end

  describe 'POST #create' do
    it 'records a company code with the entity' do
      post :create, params: { name: 'Northwind SAS', external_references: { avalara: 'NORTHWINDFR' } }, as: :json

      expect(response).to have_http_status(:created)
      expect(store.business_entities.find_by!(name: 'Northwind SAS').external_id_for('avalara')).to eq('NORTHWINDFR')
    end

    # A system that checks its ids, as the Avalara provider checks a company
    # code against the merchant's account.
    context 'when the system refuses the id' do
      let(:validator) do
        Class.new(ActiveModel::Validator) do
          def validate(reference)
            reference.errors.add(:base, 'Company code TYPO was not found') if reference.external_id == 'TYPO'
          end
        end
      end

      around do |example|
        Spree.validators.external_references.register(validator)
        example.run
      ensure
        Spree.validators.external_references.unregister(validator)
      end

      # Otherwise the merchant corrects the code and creates the entity twice.
      it 'creates nothing' do
        expect do
          post :create, params: { name: 'Northwind SAS', external_references: { avalara: 'TYPO' } }, as: :json
        end.not_to change(Spree::BusinessEntity, :count)

        expect(response).to have_http_status(:unprocessable_content)
        # No other record holds the id, so it is not reported as a conflict.
        expect(json_response['error']).to include('code' => 'invalid_external_reference', 'message' => 'Company code TYPO was not found')
      end

      it 'keeps the entity as it was on update' do
        patch :update, params: { id: entity.prefixed_id, name: 'Renamed', external_references: { avalara: 'TYPO' } }, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(entity.reload.name).to eq('Northwind GmbH')
        expect(entity.external_id_for('avalara')).to eq('NORTHWINDDE')
      end

      context 'with the refusal on the external id' do
        let(:validator) do
          Class.new(ActiveModel::Validator) do
            def validate(reference)
              reference.errors.add(:external_id, 'was not found') if reference.external_id == 'TYPO'
            end
          end
        end

        it 'is still not reported as a conflict' do
          patch :update, params: { id: entity.prefixed_id, external_references: { avalara: 'TYPO' } }, as: :json

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['code']).to eq('invalid_external_reference')
        end
      end
    end

    # Elsewhere a create naming a known external id updates its record. Here
    # that would rewrite one company's legal details with another's.
    it 'refuses a code another entity holds, and leaves that entity alone' do
      expect do
        post :create, params: { name: 'Northwind SAS', external_references: { avalara: 'NORTHWINDDE' } }, as: :json
      end.not_to change(Spree::BusinessEntity, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('conflicting_external_reference')
      expect(entity.reload.name).to eq('Northwind GmbH')
    end
  end

  describe 'PATCH #update' do
    it 'records a company code' do
      patch :update, params: { id: default_entity.prefixed_id, external_references: { avalara: 'NORTHWINDUS' } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['external_references']).to eq('avalara' => 'NORTHWINDUS')
      expect(default_entity.reload.external_id_for('avalara')).to eq('NORTHWINDUS')
    end

    it 'removes a code sent blank and keeps the other systems' do
      entity.set_external_id('erp', 'CO-02')

      patch :update, params: { id: entity.prefixed_id, external_references: { avalara: '' } }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['external_references']).to eq('erp' => 'CO-02')
    end

    it 'refuses a code another entity holds' do
      patch :update, params: { id: default_entity.prefixed_id, external_references: { avalara: 'NORTHWINDDE' } }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('conflicting_external_reference')
      expect(default_entity.reload.external_id_for('avalara')).to be_nil
    end

    it 'does not reach an entity in another store through its code' do
      other = Spree::BusinessEntity.create!(
        name: 'Acme Trading 3 GmbH',
        registration_number: 'HRB 123456',
        address: Spree::Address.new(address1: '3 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
        store: spree_stores(:other)
      )
      other.set_external_id('avalara', 'ELSEWHERE')

      patch :update, params: { id: 'external:avalara:ELSEWHERE', name: 'Taken over' }, as: :json

      expect(response).to have_http_status(:not_found)
      expect(other.reload.name).not_to eq('Taken over')
    end
  end
end
