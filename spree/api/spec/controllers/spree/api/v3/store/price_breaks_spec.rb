require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::ProductsController, 'price breaks', type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:user) { spree_customers(:jane) }
  let(:company) { Spree::Company.create!(name: 'Acme Corp', store: store) }
  let(:membership) { Spree::CompanyMembership.create!(company: company, customer: user) }
  let(:products) { [spree_products(:shirt), spree_products(:cap)] }
  let(:product) { products.first }

  before do
    products.each { |record| record.update!(status: 'active') }
    create_agreement(company, 'Wholesale', 24 => 8, 48 => 6)
    # A ladder everyone is charged by, so a caller who sees nothing is refused
    # by the rule about who may see it, not by having no breaks.
    create_ladder(Spree::PriceList.create!(name: 'Everyone', status: 'active', store: store), 36 => 7)
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  def create_agreement(assignable, name, amounts)
    catalog = Spree::Catalog.create!(name: name, active: true, store: store)
    Spree::CatalogAssignment.create!(catalog: catalog, assignable: assignable)
    create_ladder(Spree::PriceList.create!(name: name, status: 'active', store: store, catalog: catalog), amounts)
  end

  def create_ladder(price_list, amounts)
    products.flat_map { |record| record.variants.to_a }.each do |variant|
      amounts.each do |min_quantity, amount|
        Spree::Price.create!(variant: variant, currency: 'USD', price_list: price_list, min_quantity: min_quantity, amount: amount)
      end
    end
  end

  def sign_in_as(customer)
    request.headers['Authorization'] = "Bearer #{Spree::Api::V3::TestingSupport.generate_jwt(customer)}"
  end

  def price_breaks
    get :show, params: { id: product.slug, expand: 'default_variant.price_breaks' }, as: :json

    expect(response).to have_http_status(:ok)
    expect(json_response['default_variant']).to have_key('price_breaks')
    json_response['default_variant']['price_breaks']
  end

  it 'shows a company buyer the steps of their agreement, in a response no cache may share' do
    membership
    sign_in_as(user)

    expect(price_breaks).to eq(
      [
        { 'min_quantity' => 24, 'amount' => '8.00', 'currency' => 'USD' },
        { 'min_quantity' => 48, 'amount' => '6.00', 'currency' => 'USD' }
      ]
    )
    expect(response.headers['Cache-Control']).to include('private')
  end

  it 'answers an empty list when the price does not change with quantity' do
    membership
    sign_in_as(user)
    Spree::Price.where(variant: product.variants).breaks.delete_all

    expect(price_breaks).to eq([])
  end

  it 'leaves the field out unless it is asked for' do
    membership
    sign_in_as(user)
    get :show, params: { id: product.slug, expand: 'default_variant' }, as: :json

    expect(json_response['default_variant']).not_to have_key('price_breaks')
  end

  it "never shows one company another company's steps" do
    sign_in_as(user)
    other_company = Spree::Company.create!(name: 'Globex', store: store)
    Spree::CompanyMembership.create!(company: other_company, customer: user)
    create_agreement(other_company, 'Globex', 100 => 5)

    expect(price_breaks.pluck('min_quantity')).to eq([36, 100])
  end

  describe 'callers who may not see them' do
    it 'answers null to a guest' do
      expect(price_breaks).to be_nil
    end

    it 'answers null to a customer without a company' do
      sign_in_as(user)

      expect(price_breaks).to be_nil
    end

    it 'answers null to a customer who buys for several companies' do
      membership
      Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Globex', store: store), customer: user)
      sign_in_as(user)

      expect(price_breaks).to be_nil
    end

    it 'answers null to a member whose company is not active' do
      membership
      sign_in_as(user)

      with_company_activation_policy(inactive: [company]) { expect(price_breaks).to be_nil }
    end

    it 'answers null to a member who may not buy' do
      membership.update!(role: Spree::CompanyRole.create!(company: company, name: 'Viewer', permissions: ['read_company_profile']))
      sign_in_as(user)

      expect(price_breaks).to be_nil
    end
  end

  # No channel posture hides prices from a buyer for an active company, so the
  # flag is set by hand.
  it 'answers null while prices are hidden' do
    membership
    params = { store: store, currency: 'USD', user: user, expand: ['price_breaks'] }
    render = ->(extra) { Spree.api.variant_serializer.new(product.default_variant, params: params.merge(extra)).to_h }

    expect(render.call({})['price_breaks']).to be_present
    expect(render.call(hide_prices: true)['price_breaks']).to be_nil
  end

  describe 'a product list' do
    subject { get :index, params: { expand: 'variants.price_breaks' }, as: :json }

    before do
      membership
      create_agreement(company, 'Seasonal', 12 => 9)
      sign_in_as(user)
    end

    it_behaves_like 'a list without N+1 queries'

    it 'shows the steps of every variant' do
      subject

      listed = json_response['data'].select { |row| products.map(&:prefixed_id).include?(row['id']) }
      variants = listed.flat_map { |row| row['variants'] }
      steps = variants.map { |variant| variant['price_breaks'].pluck('min_quantity') }
      expect(steps.uniq).to eq([[12, 24, 48]])
    end
  end
end
