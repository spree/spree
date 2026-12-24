require 'spec_helper'

# The reason /admin/tax_rates exists: rate rows are the whole configuration of
# the internal provider, so this walks the merchant's path — configure a rate
# through the API, then observe the tax it produces on a real cart.
RSpec.describe 'Admin tax configuration', type: :request do
  use_record_fixtures

  include_context 'API v3 Admin authenticated'

  let(:country) { Spree::Country.by_iso('DE') }
  let(:address) do
    Spree::Address.create!(
      first_name: 'John',
      last_name: 'Doe',
      address1: '1 Lovely Street',
      city: 'New York',
      postal_code: '10118',
      company: 'Company',
      phone: '555-555-0199',
      country_code: country.iso,
      state_code: nil,
      state_name: 'Berlin'
    )
  end
  let(:tax_category) { Spree::TaxCategory.create!(name: 'Tax Category 1') }

  let(:cart) do
    spree_carts(:filled).tap do |cart|
      cart.update!(ship_address: address, bill_address: address)
      line_item = cart.line_items.first
      # A line takes the tax category of its variant each time it is saved.
      line_item.variant.update!(tax_category: tax_category)
      line_item.save!
    end
  end

  # Prices are quoted including German VAT.
  before { store.default_market.update!(countries: [country], tax_inclusive: true) }

  # The publishable key the storefront reads with.
  let(:store_headers) do
    { 'x-spree-api-key' => Spree::ApiKey.create!(
      name: 'API key 1',
      server_side: false,
      key_type: 'publishable',
      store: store
    ).token }
  end

  it 'configures a rate and produces the tax it describes' do
    post '/api/v3/admin/tax_rates',
         params: { name: 'German VAT', rate_percent: '19',
                   tax_category_id: tax_category.prefixed_id, country_code: 'DE' },
         headers: headers, as: :json

    expect(response).to have_http_status(:created)
    rate_id = JSON.parse(response.body)['id']
    expect(rate_id).to start_with('tax_')

    Spree::Carts::RecalculateTotals.call(cart: cart)

    expect(cart.tax_lines.reload.pluck(:amount, :taxability_reason, :country_code, :provider_id)).to eq(
      [[BigDecimal('1.6'), 'standard_rated', 'DE', 'internal']]
    )
  end

  it 'still records a treatment when the rate is zero' do
    post '/api/v3/admin/tax_rates',
         params: { name: 'German VAT', rate_percent: '19',
                   tax_category_id: tax_category.prefixed_id, country_code: 'DE' },
         headers: headers, as: :json
    rate_id = JSON.parse(response.body)['id']

    Spree::Carts::RecalculateTotals.call(cart: cart)

    patch "/api/v3/admin/tax_rates/#{rate_id}", params: { rate: '0' }, headers: headers, as: :json
    expect(response).to have_http_status(:ok)

    Spree::Carts::RecalculateTotals.call(cart: cart.reload)

    tax_line = cart.tax_lines.reload.sole
    expect(tax_line.amount).to eq(0)
    expect(tax_line.taxability_reason).to eq('zero_rated')
  end

  it 'shows the storefront the tax on a line, without the admin treatment fields' do
    post '/api/v3/admin/tax_rates',
         params: { name: 'German VAT', rate_percent: '19',
                   tax_category_id: tax_category.prefixed_id, country_code: 'DE' },
         headers: headers, as: :json

    Spree::Carts::RecalculateTotals.call(cart: cart)

    get "/api/v3/store/carts/#{cart.prefixed_id}?expand=items.tax_lines",
        headers: store_headers.merge('x-spree-token' => cart.token), as: :json

    expect(response).to have_http_status(:ok)
    tax_lines = JSON.parse(response.body)['items'].first['tax_lines']
    expect(tax_lines.length).to eq(1)
    expect(tax_lines.first).to include('label', 'rate', 'amount', 'included')
    expect(tax_lines.first['included']).to be(true)
    expect(tax_lines.first).not_to have_key('taxability_reason')
    expect(tax_lines.first).not_to have_key('country_code')
  end
end
