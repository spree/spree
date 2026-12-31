require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::ExportsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  # `read_orders` and `read_products` are what the export gate asks for, and
  # the ability resolves them from a role held on the seller.
  let(:seller_role) do
    Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_orders read_products])
  end

  let!(:mine) { spree_orders(:placed).tap { |order| order.update!(seller: seller) } }
  let(:other_seller) { spree_sellers(:northwind) }
  let!(:theirs) { spree_orders(:other_placed).tap { |order| order.update!(seller: other_seller) } }

  before do
    request.headers['Authorization'] = "Bearer #{seller_jwt_token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
  end

  describe 'POST #create' do
    it 'queues an export owned by the acting seller' do
      post :create, params: { type: 'orders' }, as: :json

      expect(response).to have_http_status(:created)

      export = Spree::Export.find_by(number: json_response['number'])
      expect(export.seller).to eq(seller)
      expect(export.store).to eq(store)
      expect(export.user).to eq(seller_user)
    end

    # The whole point of the branch: tenancy is the scope narrowing, not the
    # ability, which grants the model class store-wide.
    it "writes only this seller's orders into the file" do
      post :create, params: { type: 'orders' }, as: :json

      export = Spree::Export.find_by(number: json_response['number'])
      expect(export.records_to_export).to include(mine)
      expect(export.records_to_export).not_to include(theirs)
    end

    it 'ignores a seller named in the payload' do
      post :create, params: { type: 'orders', seller_id: other_seller.prefixed_id }, as: :json

      export = Spree::Export.find_by(number: json_response['number'])
      expect(export.seller).to eq(seller)
    end

    it 'leaves drafts out' do
      draft = spree_orders(:draft).tap { |order| order.update!(seller: seller) }

      post :create, params: { type: 'orders' }, as: :json

      export = Spree::Export.find_by(number: json_response['number'])
      expect(export.records_to_export).not_to include(draft)
    end

    # Creating one is not proof it works: generation runs in a background job,
    # so a scope that raises there returns 201 here and only surfaces as a
    # download that never arrives.
    it 'accepts a products export and can actually generate it' do
      mine = spree_products(:shirt).tap { |product| product.update!(seller: seller) }
      theirs = spree_products(:cap).tap { |product| product.update!(seller: other_seller) }

      post :create, params: { type: 'products' }, as: :json

      expect(response).to have_http_status(:created)

      export = Spree::Export.find_by(number: json_response['number'])
      expect { export.generate }.not_to raise_error
      expect(export.attachment.download).to include(mine.name)
      expect(export.attachment.download).not_to include(theirs.name)
    end

    # A type the operator can export but which cannot be narrowed to one
    # seller must never be reachable here.
    it 'refuses a type outside the seller allowlist' do
      post :create, params: { type: 'customers' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(Spree::Export.count).to eq(0)
    end

    it 'refuses an unknown type' do
      post :create, params: { type: 'nonsense' }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'keeps a results_url the store allows' do
      Spree::AllowedOrigin.create!(store: store, origin: 'https://shop.test')

      post :create, params: { type: 'orders', results_url: 'https://shop.test/sellers' }, as: :json

      export = Spree::Export.find_by(number: json_response['number'])
      expect(export.results_url).to eq('https://shop.test/sellers')
    end

    it 'drops a results_url pointing somewhere else' do
      post :create, params: { type: 'orders', results_url: 'https://evil.test/steal' }, as: :json

      export = Spree::Export.find_by(number: json_response['number'])
      expect(export.results_url).to be_nil
    end
  end

  describe 'GET #show' do
    let!(:own_export) { Spree::Exports::Orders.create!(format: 'csv', store: store, seller: seller, user: seller_user) }
    let!(:other_export) do
      Spree::Exports::Orders.create!(user: spree_admin_users(:admin), format: 'csv', store: store, seller: other_seller)
    end

    it 'reads its own' do
      get :show, params: { id: own_export.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to eq(own_export.prefixed_id)
    end

    # Missing rather than denied — the scope is rooted in the seller's own
    # exports, so another seller's id simply is not there.
    it "cannot read another seller's" do
      get :show, params: { id: other_export.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'GET #download' do
    let(:export) { Spree::Exports::Orders.create!(format: 'csv', store: store, seller: seller, user: seller_user) }

    it 'refuses while the file is still being written' do
      get :download, params: { id: export.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('export_not_ready')
    end

    it 'streams the file once it is ready' do
      export.generate

      get :download, params: { id: export.reload.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(response.headers['Content-Disposition']).to include('attachment')
      expect(response.body).to include(mine.number)
      expect(response.body).not_to include(theirs.number)
    end

    # The seller order page withholds the buyer's email, so the bulk download
    # of the same orders must not hand it over instead.
    it "withholds the buyer's email while keeping the shipping address" do
      export.generate

      get :download, params: { id: export.reload.prefixed_id }

      expect(response.body).not_to include(mine.email)
      expect(response.body).to include(mine.ship_address.address1)
    end

    it "cannot download another seller's" do
      other = Spree::Exports::Orders.create!(user: spree_admin_users(:admin), format: 'csv', store: store, seller: other_seller)

      get :download, params: { id: other.prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'an invoices export' do
    let(:seller_role) do
      Spree::Role.create!(name: 'Seller', resource: seller, permissions: %w[read_orders read_seller_earnings])
    end

    let(:marketplace) { Spree::BusinessEntity.create!(name: 'Acme GmbH', store: store) }

    def create_invoice(number, **attributes)
      Spree::Invoice.create!(
        number: number, store: store, source: 'uploaded', kind: 'invoice', issued_on: Date.current, currency: 'USD', total: 100,
        file: { io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: "#{number}.pdf", content_type: 'application/pdf' },
        **attributes
      )
    end

    def create_commission_invoice(number, for_seller)
      payout = Spree::SellerPayout.create!(
        currency: 'USD', amount: 20, provider: 'Spree::PayoutProvider::System', seller: for_seller, store: store
      )
      create_invoice(number, seller_payout: payout, issuer: marketplace)
    end

    def export_invoices
      post :create, params: { type: 'invoices' }, as: :json
      expect(response).to have_http_status(:created)
      Spree::Export.find_by(number: json_response['number']).tap(&:generate).reload
    end

    before do
      create_invoice('MINE-1', order: mine, issuer: seller)
      create_invoice('THEIRS-1', order: theirs, issuer: other_seller)
      create_commission_invoice('COM-MINE', seller)
      create_commission_invoice('COM-THEIRS', other_seller)
    end

    it "holds the seller's own invoices and commission invoices, without the marketplace's references" do
      rows = CSV.parse(export_invoices.attachment.download, headers: true)

      expect(rows.pluck('Number')).to contain_exactly('MINE-1', 'COM-MINE')
      expect(rows.headers).to eq(Spree::Exports::Invoices::SELLER_HEADERS)
      expect(rows.find { |row| row['Number'] == 'COM-MINE' }['Issuer']).to eq('Acme GmbH')
    end

    it 'leaves commission invoices out for a teammate who may not read earnings' do
      seller_role.update!(permissions: %w[read_orders])

      expect(CSV.parse(export_invoices.attachment.download, headers: true).pluck('Number')).to eq(['MINE-1'])
    end

    it 'refuses a file holding commission invoices to a teammate who may not read earnings' do
      export = export_invoices
      seller_role.update!(permissions: %w[read_orders])
      # The first request leaves its permissions memoized on the controller.
      @controller = described_class.new

      get :download, params: { id: export.prefixed_id }

      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'authorization' do
    it 'refuses a seller whose role does not read orders' do
      seller_role.update!(permissions: %w[read_products])

      post :create, params: { type: 'orders' }, as: :json

      expect(response).to have_http_status(:forbidden)
    end

    it 'refuses a request naming no seller' do
      request.headers['X-Spree-Seller-Id'] = nil

      post :create, params: { type: 'orders' }, as: :json

      expect(response).to have_http_status(:forbidden)
    end
  end
end
