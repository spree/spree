require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::OptionTypesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  let(:token) do
    Spree::Api::V3::TestingSupport.generate_jwt(
      seller_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER
    )
  end

  let!(:option_type) { Spree::OptionType.create!(store: store, name: 'size', label: 'Size') }
  let!(:small) { Spree::OptionValue.create!(option_type: option_type, name: 'small', label: 'Small', position: 1) }
  let!(:large) { Spree::OptionValue.create!(option_type: option_type, name: 'large', label: 'Large', position: 2) }

  before do
    request.headers['Authorization'] = "Bearer #{token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  describe 'GET #index' do
    it "lists the store's option types with their values so a seller can build variants" do
      get :index, params: { expand: 'option_values' }, as: :json

      expect(response).to have_http_status(:ok)
      size = json_response['data'].find { |row| row['id'] == option_type.prefixed_id }
      expect(size['label']).to eq('Size')
      expect(size['option_values'].pluck('label')).to eq(%w[Small Large])
    end

    it "leaves out another store's option types" do
      elsewhere = Spree::OptionType.create!(label: 'Option Type 2', store: spree_stores(:other), name: 'elsewhere')

      get :index, as: :json

      expect(json_response['data'].pluck('id')).not_to include(elsewhere.prefixed_id)
    end

    # The product form resolves a product type's option types by id, since
    # the list it loads is one page.
    it 'narrows to the ids named' do
      other = Spree::OptionType.create!(label: 'Option Type 3', store: store, name: 'colour')

      get :index, params: { q: { id_in: [other.prefixed_id] } }, as: :json

      expect(json_response['data'].pluck('id')).to eq([other.prefixed_id])
    end

    # How the operator maintains the vocabulary is not a seller's to read.
    it 'withholds what the operator keeps to maintain the option type' do
      get :index, as: :json

      expect(json_response['data'].first).not_to include('metadata', 'filterable', 'created_at', 'updated_at')
    end

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, params: { expand: 'option_values' }, as: :json }

      let!(:records) do
        Array.new(2) do
          type = Spree::OptionType.create!(name: "option-type-#{SecureRandom.hex(3)}", label: "Option Type #{SecureRandom.hex(3)}", store: store)
          2.times do
            Spree::OptionValue.create!(name: "option-value-#{SecureRandom.hex(3)}", label: "Option Value #{SecureRandom.hex(3)}", option_type: type)
          end
        end
      end
    end

    # The list exists for the product form, so it opens with the key that
    # reads products.
    context 'without read_products' do
      let(:seller_role) { Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_orders]) }

      it 'is forbidden' do
        get :index, as: :json

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'without a token' do
      let(:token) { nil }

      it 'is unauthorized' do
        request.headers['Authorization'] = nil

        get :index, as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'GET #show' do
    it 'returns the option type with its values' do
      get :show, params: { id: option_type.prefixed_id, expand: 'option_values' }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['name']).to eq('size')
      expect(json_response['option_values'].pluck('id')).to eq([small.prefixed_id, large.prefixed_id])
    end

    it "404s on another store's option type" do
      elsewhere = Spree::OptionType.create!(label: 'Option Type 5', store: spree_stores(:other), name: 'elsewhere')

      get :show, params: { id: elsewhere.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  # Sellers only add. `write_products` grants `manage` on option types in the
  # ability, so the missing routes are what protect the shared list.
  describe 'changing an option type or its values' do
    it 'is not routable' do
      expect(patch: '/api/v3/seller/option_types/opt_x').not_to be_routable
      expect(delete: '/api/v3/seller/option_types/opt_x').not_to be_routable
      expect(patch: '/api/v3/seller/option_types/opt_x/option_values/optval_x').not_to be_routable
      expect(delete: '/api/v3/seller/option_types/opt_x/option_values/optval_x').not_to be_routable
    end
  end

  describe 'POST #create' do
    def add_type(params = { label: 'Material' })
      post :create, params: params, as: :json
    end

    def allow_additions(level)
      allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return(level)
    end

    it 'refuses while the marketplace manages its option types' do
      expect { add_type }.not_to change(Spree::OptionType, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to eq('The marketplace manages its option types, so sellers cannot add one.')
    end

    it 'refuses at the values level too' do
      allow_additions('values')

      add_type

      expect(response).to have_http_status(:unprocessable_content)
    end

    context 'when sellers may add types and values' do
      before { allow_additions('types_and_values') }

      it 'adds a type out of the storefront filters, recording the seller' do
        add_type(label: 'Material', kind: 'buttons')

        expect(response).to have_http_status(:created)
        material = Spree::OptionType.find_by_prefix_id!(json_response['id'])
        expect([material.name, material.kind, material.filterable, material.added_by_seller]).to eq(['material', 'buttons', false, seller])
        expect(json_response).not_to include('added_by_seller_id', 'filterable')
      end

      it 'answers an existing name with that type, unchanged' do
        add_type(label: 'SIZE', kind: 'color_swatch')

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(option_type.prefixed_id)
        expect(option_type.reload.slice(:label, :kind)).to eq('label' => 'Size', 'kind' => 'dropdown')
      end

      it 'ignores what a seller may not set' do
        add_type(label: 'Material', filterable: true, position: 1)

        expect(Spree::OptionType.find_by!(name: 'material').filterable).to be(false)
      end

      it 'asks for a Latin name when the label has none, and takes one beside it' do
        add_type(label: '素材')

        expect(response).to have_http_status(:unprocessable_content)
        expect(json_response['error']['message']).to include('Latin letters')

        add_type(label: '素材', name: 'material')

        expect(response).to have_http_status(:created)
      end

      it 'refuses a label longer than 100 characters' do
        add_type(label: 'M' * 101)

        expect(response).to have_http_status(:unprocessable_content)
      end

      context 'for a seller that is not approved' do
        let(:seller) { Spree::Seller.create!(name: 'Seller 1', status: 'onboarding', store: store) }

        it 'refuses' do
          add_type

          expect(response).to have_http_status(:unprocessable_content)
        end
      end

      context 'without write_products' do
        let(:seller_role) { Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_products]) }

        it 'is forbidden' do
          add_type

          expect(response).to have_http_status(:forbidden)
        end
      end
    end
  end
end
