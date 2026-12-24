require 'spec_helper'

RSpec.describe Spree::Customers::DataExport do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) do
    Spree.customer_class.create!(
      password: 'secret123',
      email: 'buyer@example.com',
      first_name: 'Ada',
      last_name: 'Lovelace'
    )
  end

  subject(:payload) { described_class.new(customer: customer, store: store).call }

  it 'reports the account the request is about' do
    expect(payload[:account]).to include(
      email: 'buyer@example.com',
      first_name: 'Ada',
      last_name: 'Lovelace'
    )
  end

  it 'stamps when the copy was produced' do
    expect(payload[:exported_at]).to be_present
  end

  it 'reports the marketing consent state alongside its provenance' do
    customer.update!(accepts_email_marketing: true)

    expect(payload[:marketing_consent]).to include(accepts_email_marketing: true)
    expect(payload[:marketing_consent][:consent_updated_at]).to be_present
  end

  it 'includes the consent history behind the booleans' do
    Spree::ConsentRecord.create!(
      source: 'registration',
      accepted: true,
      store: store,
      owner: customer,
      purpose: Spree::ConsentRecord::TERMS_OF_SERVICE
    )

    purposes = payload[:consent_records].map { |record| record[:purpose] }

    expect(purposes).to include(Spree::ConsentRecord::TERMS_OF_SERVICE)
  end

  context 'with orders' do
    let!(:order) { spree_orders(:placed).tap { |order| order.update!(customer: customer) } }

    it 'includes completed orders with their line items' do
      exported = payload[:orders].first

      expect(exported[:number]).to eq(order.number)
      expect(exported[:line_items]).to be_present
    end

    it 'includes what the shopper wrote on each line' do
      definition = Spree::CustomFieldDefinition.create!(
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true,
        store: store,
        namespace: 'custom'
      )
      order.line_items.first.set_custom_field(definition, 'Sam')

      expect(payload[:orders].first[:line_items].first[:custom_fields]).to eq([{ key: 'engraving', value: 'Sam' }])
    end

    it 'includes the gift card recipients the person named' do
      gift_card = spree_products(:shirt).tap { |product| product.update!(gift_card: true) }
      line_item = Spree::LineItem.create!(order: order, variant: gift_card.default_variant, quantity: 1, price: 50)
      line_item.assign_gift_card_recipient(email: 'friend@example.com', name: 'Alex', message: 'Enjoy')

      exported_line = payload[:orders].first[:line_items].find { |line| line[:gift_card_recipient] }

      expect(exported_line[:gift_card_recipient]).to include(email: 'friend@example.com', name: 'Alex', message: 'Enjoy')
    end

    it 'leaves incomplete carts out' do
      spree_orders(:empty).tap { |order| order.update!(customer: customer) }

      expect(payload[:orders].length).to eq(1)
    end
  end

  context 'with an address book' do
    let!(:address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer,
        address1: '5 Baker Street'
      )
    end

    it 'includes the addresses the shop holds' do
      expect(payload[:addresses].map { |a| a[:address1] }).to include('5 Baker Street')
    end
  end

  describe 'abandoned checkouts' do
    # The fixture carts are for buyer@example.com.
    let(:customer) { spree_customers(:jane) }
    let!(:cart) { Spree::Cart.create!(currency: 'USD', customer: customer, store: store) }

    it 'discloses them, because they are retained data about this person' do
      expect(payload[:carts].length).to eq(1)
    end
  end

  describe 'consent given before the account existed' do
    let!(:guest_consent) do
      order = spree_orders(:placed)
      Spree::ConsentRecord.create!(
        source: 'registration',
        accepted: true,
        store: store,
        owner: order,
        email: 'buyer@example.com',
        purpose: Spree::ConsentRecord::EMAIL_MARKETING
      )
    end

    it 'includes rows the order owns but which are about this person' do
      purposes = payload[:consent_records].map { |record| record[:purpose] }

      expect(purposes).to include(Spree::ConsentRecord::EMAIL_MARKETING)
    end
  end

  # Erasure reaches guest rows and removed addresses, so an access response
  # that skipped them would understate what the store holds — and what it is
  # about to wipe.
  describe 'history the account does not own' do
    let!(:guest_order) do
      spree_orders(:placed).tap do |order|
        order.update_columns(customer_id: nil, email: 'buyer@example.com')
      end
    end

    it 'includes an order placed as a guest' do
      expect(payload[:orders].map { |o| o[:number] }).to include(guest_order.number)
    end

    it 'includes an address the person removed' do
      removed = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer,
        address1: '1 Old Street'
      )
      removed.update_columns(deleted_at: 1.day.ago)

      expect(payload[:addresses].map { |a| a[:address1] }).to include('1 Old Street')
    end
  end

  it 'discloses a tax registration held on the account' do
    Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000016', owner: customer)

    expect(payload[:tax_identifiers]).not_to be_empty
  end

  it 'includes a newsletter sign-up made before the account existed' do
    Spree::NewsletterSubscriber.create!(store: store, email: customer.email).
      update_columns(customer_id: nil)

    expect(payload[:marketing_consent][:newsletter_subscriptions]).not_to be_empty
  end

  it 'produces a payload that survives a JSON round trip' do
    expect { JSON.parse(JSON.generate(payload)) }.not_to raise_error
  end

  # Whatever erasure treats as personal data, an access request has to
  # disclose. The two answer the same question about the same columns, so a
  # field reachable by one and not the other is a defect in whichever is
  # behind — usually the export, which is written per-section by hand.
  # Customer and order emails keep the casing they were typed in; newsletter
  # addresses are stored downcased. One person can therefore be recorded under
  # two spellings of the same address.
  describe 'an address the person typed differently' do
    let!(:guest_order) do
      spree_orders(:placed).
        tap { |order| order.update_columns(customer_id: nil, email: customer.email.upcase) }
    end

    it 'includes a guest order placed under different casing' do
      numbers = payload[:orders].map { |order| order[:number] }

      expect(numbers).to include(guest_order.number)
    end

    it 'includes a newsletter sign-up under different casing' do
      Spree::NewsletterSubscriber.create!(store: store, email: customer.email.downcase).
        update_columns(customer_id: nil)

      expect(payload[:marketing_consent][:newsletter_subscriptions]).not_to be_empty
    end
  end

  describe 'agreement with what erasure removes' do
    # The fixture carts are for buyer@example.com.
    let(:customer) { spree_customers(:jane) }

    it 'discloses the tracking and merchant notes held against the account' do
      customer.update_columns(metadata: { 'crm_segment' => 'wholesale' })

      expect(payload[:account][:metadata]).to eq('crm_segment' => 'wholesale')
    end

    it 'discloses the address an order was placed from and its annotations' do
      order = spree_orders(:placed).tap { |order| order.update!(customer: customer) }
      order.update_columns(last_ip_address: '203.0.113.9', metadata: { 'source' => 'campaign' })

      exported = payload[:orders].first

      expect(exported[:last_ip_address]).to eq('203.0.113.9')
      expect(exported[:metadata]).to eq('source' => 'campaign')
    end

    # A note staff wrote about someone is still about them, and erasure
    # already treats it that way by clearing it.
    it 'discloses the address fields erasure clears' do
      address = Spree::Address.create!(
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
      address.update_columns(alternative_phone: '555-0100', latitude: 51.52, longitude: -0.15)

      exported = payload[:addresses].find { |row| row[:alternative_phone].present? }

      expect(exported[:alternative_phone]).to eq('555-0100')
      expect(exported[:latitude]).to be_present
    end

    # Erasure removes these rows in every store, so the export cannot show one.
    # The email branch is for consent given before an account existed. A row
    # another account owns is that person's, however the address now reads.
    it 'leaves another account\'s consent alone' do
      neighbour = Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: customer.email.sub('@', '+other@')
      )
      theirs = Spree::ConsentRecord.create!(
        store: store, owner: neighbour, purpose: Spree::ConsentRecord::EMAIL_MARKETING,
        source: 'account', accepted: true, email: customer.email,
        ip_address: '198.51.100.7', recorded_at: Time.current
      )

      addresses = payload[:consent_records].map { |row| row[:ip_address] }

      expect(addresses).not_to include(theirs.ip_address)
    end

    it 'discloses a consent given in another store' do
      other_store = Spree::Store.create!(
        name: 'Other Store 1',
        code: 'other-1',
        url: 'other1.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )
      Spree::ConsentRecord.create!(
        store: other_store, owner: customer, purpose: Spree::ConsentRecord::EMAIL_MARKETING,
        source: 'account', accepted: true, email: customer.email, recorded_at: Time.current
      )

      expect(payload[:consent_records]).not_to be_empty
    end

    # Customers belong to a store, so another store's sign-up at this address
    # is that store's customer's, not this one's.
    it 'leaves out a newsletter sign-up in another store' do
      other_store = Spree::Store.create!(
        name: 'Other Store 2',
        code: 'other-2',
        url: 'other2.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )
      Spree::NewsletterSubscriber.create!(store: other_store, email: customer.email)

      expect(payload[:marketing_consent][:newsletter_subscriptions]).to be_empty
    end

    it 'names a purchase order the buyer uploaded' do
      order = spree_orders(:placed).tap { |order| order.update!(customer: customer) }
      order.po_document.attach(
        io: StringIO.new('%PDF-1.4 letterhead'),
        filename: 'acme-po.pdf', content_type: 'application/pdf'
      )

      exported = payload[:orders].find { |row| row[:number] == order.number }

      expect(exported[:po_document]).to eq('acme-po.pdf')
    end

    it 'discloses the note staff kept on the account' do
      customer.update_columns(internal_note: 'asked twice about the refund')

      expect(payload[:account][:internal_note]).to eq('asked twice about the refund')
    end

    it 'discloses where a split checkout was going' do
      address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        address1: '5 Baker Street'
      )
      group = Spree::OrderGroup.create!(currency: 'USD', email: 'buyer@example.com', store: store, customer: customer)
      group.update_columns(bill_address_id: address.id, ship_address_id: address.id)

      exported = payload[:order_groups].find { |row| row[:number] == group.number }

      expect(exported[:shipping_address][:address1]).to eq('5 Baker Street')
    end

    it 'discloses the contact and device details on a consent record' do
      Spree::ConsentRecord.create!(
        store: store, owner: customer, purpose: Spree::ConsentRecord::EMAIL_MARKETING,
        source: 'account', accepted: true, email: customer.email,
        ip_address: '203.0.113.9', user_agent: 'Mozilla/5.0', recorded_at: Time.current
      )

      exported = payload[:consent_records].first

      expect(exported[:ip_address]).to eq('203.0.113.9')
      expect(exported[:user_agent]).to eq('Mozilla/5.0')
    end

    # Erasure matches guest rows in the customer's store only, and so does the export.
    it 'leaves out a guest checkout left at this address in another store' do
      other_store = Spree::Store.create!(
        name: 'Other Store 3',
        code: 'other-3',
        url: 'other3.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )
      Spree::Cart.create!(currency: 'USD', customer: nil, store: other_store, email: customer.email)

      expect(payload[:carts].pluck(:email)).not_to include(customer.email)
    end

    it 'discloses an order staff drafted but never placed' do
      draft = spree_orders(:draft).tap { |order| order.update!(customer: customer) }
      draft.update_columns(customer_note: 'quote for Ada', last_ip_address: '203.0.113.9')

      exported = payload[:draft_orders].find { |order| order[:number] == draft.number }

      expect(exported[:customer_note]).to eq('quote for Ada')
      expect(exported[:last_ip_address]).to eq('203.0.113.9')
    end

    def guest_card(name)
      Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        name: name,
        number: '4111111111111111',
        verification_value: 123,
        month: 12,
        year: 1.year.from_now.year,
        cc_type: 'visa'
      )
    end

    it 'discloses a card left on an unfinished checkout' do
      cart = Spree::Cart.create!(currency: 'USD', customer: customer, store: store)
      card = guest_card('Ada Abandoned')
      Spree::Payment.create!(cart: cart, source: card, payment_method: card.payment_method, amount: 0)

      expect(payload[:payment_sources].map { |source| source[:name] }).to include('Ada Abandoned')
    end

    it 'discloses a card used at guest checkout' do
      guest_order = spree_orders(:placed)
      guest_order.update_columns(customer_id: nil, email: customer.email)
      card = guest_card('Ada Lovelace')
      Spree::Payment.create!(order: guest_order, source: card, payment_method: card.payment_method, amount: 45.75)

      expect(payload[:payment_sources].map { |source| source[:name] }).to include('Ada Lovelace')
    end

    it 'discloses the accounts the person linked, without their tokens' do
      Spree::UserIdentity.create!(provider: 'email', user: customer, uid: 'linked-12345', access_token: 'secret-token')

      exported = payload[:connected_logins].first

      expect(exported[:provider]).to eq('email')
      expect(exported[:uid]).to eq('linked-12345')
      expect(exported.values).not_to include('secret-token')
    end

    it 'discloses where an abandoned checkout was going, and its note' do
      cart = Spree::Cart.create!(currency: 'USD', customer: customer, store: store)
      address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        address1: '5 Baker Street'
      )
      cart.update_columns(bill_address_id: address.id, ship_address_id: address.id,
                          customer_note: 'leave at the back door')

      exported = payload[:carts].first

      expect(exported[:customer_note]).to eq('leave at the back door')
      expect(exported[:shipping_address][:address1]).to eq('5 Baker Street')
    end

    it 'discloses the same for an abandoned checkout' do
      cart = Spree::Cart.create!(currency: 'USD', customer: customer, store: store)
      cart.update_columns(last_ip_address: '203.0.113.9', metadata: { 'source' => 'campaign' })

      exported = payload[:carts].first

      expect(exported[:last_ip_address]).to eq('203.0.113.9')
      expect(exported[:metadata]).to eq('source' => 'campaign')
    end

    it 'discloses what the shopper filled in at checkout' do
      cart = Spree::Cart.create!(currency: 'USD', customer: customer, store: store)
      definition = Spree::CustomFieldDefinition.create!(
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: store,
        namespace: 'checkout',
        key: 'gift_message',
        storefront_writable: true
      )
      cart.set_custom_field(definition, 'Happy birthday, Sam')

      expect(payload[:carts].first[:custom_fields]).to eq([{ key: 'gift_message', value: 'Happy birthday, Sam' }])
    end

    it "discloses what the shopper wrote on the cart's lines" do
      cart = Spree::Cart.create!(currency: 'USD', customer: customer, store: store)
      definition = Spree::CustomFieldDefinition.create!(
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true,
        store: store,
        namespace: 'custom'
      )
      line_item = Spree::LineItem.create!(cart: cart, variant: spree_variants(:shirt), quantity: 1, price: 10)
      line_item.set_custom_field(definition, 'Sam')

      expect(payload[:carts].first[:line_items].first[:custom_fields]).to eq([{ key: 'engraving', value: 'Sam' }])
    end
  end
end
