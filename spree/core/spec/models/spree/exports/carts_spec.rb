require 'spec_helper'

RSpec.describe Spree::Exports::Carts, type: :model do
  use_record_fixtures :catalog

  let(:store) { @default_store }
  let(:user) { spree_admin_users(:admin) }
  let(:customer) { spree_customers(:jane) }
  let!(:abandoned) do
    Spree::Cart.create!(
      store: store, currency: 'USD', email: 'buyer@example.com', customer: customer, accept_marketing: true,
      bill_address: spree_addresses(:home).tap { |address| address.update!(first_name: 'Ada', last_name: 'Lovelace') }
    ).tap do |cart|
      cart.line_items.create!(variant: spree_variants(:cap), quantity: 1, price: 10)
      cart.recalculate_totals!
      cart.update_columns(created_at: Time.utc(2026, 11, 2, 12, 0), updated_at: 2.days.ago)
    end
  end
  let!(:guest) { Spree::Cart.create!(store: store, currency: 'USD').tap { |cart| cart.update_columns(updated_at: 2.days.ago) } }
  let!(:active) { Spree::Cart.create!(store: store, currency: 'USD', email: 'browsing@example.com') }
  let!(:completed) do
    Spree::Cart.create!(
      currency: 'USD',
      store: store,
      email: 'done@example.com'
    ).tap { |cart| cart.update_columns(completed_at: 2.days.ago, updated_at: 2.days.ago) }
  end

  def export_rows(search_params: nil, record_selection: 'filtered', creator: user)
    export = described_class.create!(store: store, user: creator, search_params: search_params, record_selection: record_selection)
    export.generate
    CSV.parse(export.attachment.download, headers: true)
  end

  it 'is the carts export, read with the orders permission' do
    expect(described_class.api_type).to eq('carts')
    expect(described_class.required_scope).to eq(:orders)
    expect(described_class.model_class).to eq(Spree::Cart)
    expect(Spree::Export.available_types).to include(described_class)
  end

  it 'writes one row per open cart, with its status, who started it and what it holds' do
    allow(store).to receive(:preferred_timezone).and_return('Europe/Warsaw')

    rows = export_rows

    expect(rows.headers).to eq(Spree::CSV::CartPresenter::HEADERS)
    expect(rows.to_h { |row| [row['Cart ID'], row['Status']] }).to eq(
      abandoned.prefixed_id => 'abandoned', guest.prefixed_id => 'abandoned', active.prefixed_id => 'active'
    )
    expect(rows.find { |row| row['Cart ID'] == abandoned.prefixed_id }.to_h).to include(
      'Email' => 'buyer@example.com', 'Name' => 'Ada Lovelace', 'Customer ID' => customer.prefixed_id,
      'Agreed to Marketing at Checkout' => 'Yes', 'Started At' => '2026-11-02 13:00:00', 'Items' => '1',
      'Total' => Spree::Money::Rounding.format(abandoned.total, 'USD'), 'Currency' => 'USD'
    )
  end

  it "writes a signed-in customer's email and name when the cart has none of its own" do
    member = Spree.customer_class.create!(
      password: 'secret123',
      email: 'member@example.com',
      first_name: 'Grace',
      last_name: 'Hopper'
    )
    cart = Spree::Cart.create!(currency: 'USD', store: store, email: nil, customer: member, bill_address: nil, ship_address: nil)

    row = export_rows(search_params: { search: 'member@' }).find { |line| line['Cart ID'] == cart.prefixed_id }

    expect(row.to_h).to include('Email' => 'member@example.com', 'Name' => 'Grace Hopper')
  end

  it 'exports the filtered list, by status and who can be contacted' do
    expect(export_rows(search_params: { with_status: ['abandoned'] }).pluck('Cart ID')).
      to contain_exactly(abandoned.prefixed_id, guest.prefixed_id)
    expect(export_rows(search_params: { with_status: ['active'], contactable: '1' }).pluck('Cart ID')).to eq([active.prefixed_id])
  end

  it "narrows by the draft order list's filters: the item's SKU, the billing name and the currency" do
    abandoned.update_columns(currency: 'EUR')
    sku = abandoned.line_items.first.variant.sku

    rows = export_rows(search_params: { line_items_variant_sku_eq: sku, bill_address_last_name_cont: 'Lovelace', currency_eq: 'EUR' })

    expect(rows.pluck('Cart ID')).to eq([abandoned.prefixed_id])
    expect(export_rows(search_params: { line_items_variant_sku_eq: sku, currency_eq: 'USD' })).to be_empty
  end

  it 'writes a cart once when several of its lines match a filter through its items' do
    seller = spree_sellers(:northwind)
    Spree::LineItem.create!(variant: spree_variants(:shirt), quantity: 1, price: 10, cart: abandoned, order: nil)
    abandoned.line_items.update_all(seller_id: seller.id)

    rows = export_rows(search_params: { line_items_seller_id_eq: seller.prefixed_id })

    expect(rows.pluck('Cart ID')).to eq([abandoned.prefixed_id])
  end

  it 'never includes a completed cart, whatever the filters or selection ask for' do
    asking_for_it = { email_eq: 'done@example.com', completed_at_not_null: '1' }

    expect(export_rows(search_params: asking_for_it)).to be_empty
    expect(export_rows(search_params: asking_for_it, record_selection: 'all').pluck('Cart ID')).
      to contain_exactly(abandoned.prefixed_id, guest.prefixed_id, active.prefixed_id)
  end

  it "never includes another store's carts" do
    Spree::Cart.create!(currency: 'USD', store: spree_stores(:other), email: 'elsewhere@example.com')

    expect(export_rows.pluck('Email')).not_to include('elsewhere@example.com')
  end

  it 'is empty for a creator who may not read orders' do
    catalog_staff = Spree.admin_user_class.create!(email: 'staff@example.com', password: 'secret123').tap do |staff|
      Spree::RoleUser.create!(
        user: staff,
        role: Spree::Role.create!(name: 'Catalog', resource: store, permissions: %w[read_products])
      )
    end

    expect(export_rows(creator: catalog_staff)).to be_empty
  end

  it 'lists the carts for a creator who may read orders' do
    support_staff = Spree.admin_user_class.create!(email: 'staff@example.com', password: 'secret123').tap do |staff|
      Spree::RoleUser.create!(
        user: staff,
        role: Spree::Role.create!(name: 'Support', resource: store, permissions: %w[read_orders])
      )
    end

    expect(export_rows(creator: support_staff).size).to eq(3)
  end

  it 'cannot be run by a seller' do
    export = described_class.new(store: store, seller: spree_sellers(:newcomer))

    expect(export).not_to be_valid
    expect(export.errors).to include(:type)
  end
end
