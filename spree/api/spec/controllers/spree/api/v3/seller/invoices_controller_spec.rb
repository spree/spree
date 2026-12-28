require 'spec_helper'

RSpec.describe Spree::Api::V3::Seller::InvoicesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Seller'

  let(:seller_user) do
    Spree.admin_user_class.create!(email: 'seller-staffer@example.com', password: 'secret123').tap do |user|
      seller.add_user(user)
    end
  end
  let(:token) do
    Spree::Api::V3::TestingSupport.generate_jwt(seller_user, audience: Spree::Api::V3::JwtAuthentication::JWT_AUDIENCE_SELLER)
  end

  def create_invoice(issuer:, **attributes)
    number = "INV-#{Spree::Invoice.count + 1}"
    Spree::Invoice.create!(
      number: number, issuer: issuer, store: store, source: 'uploaded', kind: 'invoice',
      issued_on: Date.current, currency: 'USD', total: 100,
      file: { io: StringIO.new("%PDF-1.4\n%%EOF\n"), filename: "#{number}.pdf", content_type: 'application/pdf' },
      **attributes
    )
  end

  before do
    request.headers['Authorization'] = "Bearer #{token}"
    request.headers['X-Spree-Seller-Id'] = seller.prefixed_id
    spree_orders(:shipped, :other_shipped).each do |order|
      order.update!(seller: seller)
      create_invoice(issuer: seller, order: order)
    end
    create_invoice(issuer: Spree::BusinessEntity.create!(name: 'Acme GmbH', store: store), seller_payout: Spree::SellerPayout.create!(
      currency: 'USD',
      amount: 20,
      provider: 'Spree::PayoutProvider::System',
      seller: seller,
      store: store
    ))
  end

  describe 'GET #index' do
    it "lists the seller's invoices and commission invoices only" do
      order = spree_orders(:ready_to_ship).tap { |order| order.update!(seller: spree_sellers(:newcomer)) }
      create_invoice(issuer: spree_sellers(:newcomer), order: order)

      get :index, as: :json

      expect(json_response['data'].size).to eq(3)
    end

    it_behaves_like 'a list without N+1 queries' do
      subject { get :index, as: :json }
    end
  end
end
