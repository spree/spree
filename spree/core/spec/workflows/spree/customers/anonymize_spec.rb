require 'spec_helper'

RSpec.describe Spree::Customers::Anonymize do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) do
    Spree.customer_class.create!(
      password: 'secret123',
      email: 'buyer@example.com',
      first_name: 'Ada',
      last_name: 'Lovelace',
      phone: '+44 20 7946 0958'
    )
  end

  subject(:result) { described_class.call(customer: customer, store: store) }

  describe 'the account' do
    it 'replaces the identifying fields and keeps the row' do
      result
      customer.reload

      expect(customer.email).to match(/\Aanonymized-[0-9a-f-]+@example\.invalid\z/)
      expect(customer.first_name).to eq('Redacted')
      expect(customer.last_name).to eq('Redacted')
      expect(customer.phone).to be_nil
      expect(customer).to be_persisted
    end

    it 'stamps when the erasure happened' do
      expect { result }.to change { customer.reload.anonymized_at }.from(nil)
    end

    it 'withdraws marketing consent and records why' do
      customer.update!(accepts_email_marketing: true)

      result
      customer.reload

      expect(customer.accepts_email_marketing).to be(false)
      expect(customer.email_marketing_consent_source).to eq('anonymization')
    end

    # Leaving the credential would make the erasure reversible: whoever knew
    # the old password could sign back in, write the name and phone back, and
    # a second erasure would be refused as already done.
    it 'stops the old password working' do
      expect(customer.valid_password?('secret123')).to be(true)

      result

      expect(customer.reload.valid_password?('secret123')).to be(false)
    end

    # Personal data can come back onto an erased account — a new address, a
    # tax registration, a note typed by staff. Refusing a second run would
    # leave it there with nothing able to remove it, so erasing again is
    # allowed and is the cleanup path.
    it 'erases again, because data can come back afterwards' do
      described_class.call(customer: customer, store: store)
      Spree::Address.create!(
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer.reload,
        first_name: 'Ada',
        address1: '10 Downing Street'
      )

      second = described_class.call(customer: customer.reload, store: store)

      expect(second).to be_success
      expect(Spree::Address.where(owner: customer).pluck(:address1).uniq).to eq(['Redacted'])
    end

    it 'keeps the date the person was first forgotten' do
      described_class.call(customer: customer, store: store)
      first_erased_at = customer.reload.anonymized_at

      travel(1.day) do
        described_class.call(customer: customer.reload, store: store)
      end

      expect(customer.reload.anonymized_at).to be_within(1.second).of(first_erased_at)
    end
  end

  describe 'the address book' do
    let!(:address) do
      Spree::Address.create!(
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        company: 'Company',
        owner: customer,
        first_name: 'Ada',
        address1: '5 Baker Street',
        postal_code: '90210',
        phone: '+1 555 0142'
      )
    end

    it 'redacts the street line and phone but keeps the jurisdiction' do
      original_country = address.country_code
      original_city = address.city

      result
      address.reload

      expect(address.address1).to eq('Redacted')
      expect(address.first_name).to eq('Redacted')
      expect(address.phone).to be_nil
      expect(address.country_code).to eq(original_country)
      expect(address.city).to eq(original_city)
    end

    it 'truncates the postcode rather than clearing it' do
      result

      expect(address.reload.postal_code).to eq('90')
    end

    it 'soft-deletes the customer\'s own entries' do
      result

      expect(address.reload.deleted_at).to be_present
    end

    it 'reaches an address the customer had already removed' do
      old_address = Spree::Address.create!(
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer,
        address1: '1 Old Street',
        first_name: 'Ada'
      )
      old_address.update_columns(deleted_at: 1.day.ago)

      result
      old_address.reload

      expect(old_address.address1).to eq('Redacted')
      expect(old_address.first_name).to eq('Redacted')
    end
  end

  describe 'past orders' do
    let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: customer) } }

    before do
      order.update_columns(email: 'buyer@example.com', customer_note: 'leave with neighbour', last_ip_address: '203.0.113.4')
    end

    it 'erases what the shopper wrote on the order lines, which stay' do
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
      line_item = order.line_items.first
      line_item.set_custom_field(definition, 'Sam')

      result

      expect(line_item.reload.custom_fields).to be_empty
    end

    it 'erases a translation staff wrote of it too' do
      store.default_market.update!(supported_locales: 'en,de')
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: store,
        key: 'gift_message'
      )
      order.set_custom_field(definition, 'For Sam').upsert_translations('de' => { 'value' => 'Für Sam' })

      expect { result }.to change(Spree::CustomField::Translation, :count).from(1).to(0)
    end

    it 'keeps the financial record intact' do
      original_total = order.total
      original_item_total = order.item_total
      line_item_count = order.line_items.count

      result
      order.reload

      expect(order.total).to eq(original_total)
      expect(order.item_total).to eq(original_item_total)
      expect(order.line_items.count).to eq(line_item_count)
      expect(order).to be_persisted
    end

    it 'deletes the staff comments on its timeline and keeps the other entries' do
      Spree::Activity.create!(kind: 'comment', category: 'comments', subject: order, body: 'John called from 555-0100')
      placed = Spree::Activity.create!(subject: order, kind: 'order.placed', category: 'order', body: nil)

      result

      expect(order.activities.reload).to eq([placed])
    end

    it 'deletes the staff comments on the customer’s own timeline' do
      Spree::Activity.create!(kind: 'comment', category: 'comments', subject: customer, body: 'Prefers calls after 5pm')
      created = Spree::Activity.create!(subject: customer, kind: 'user.created', category: 'customer', body: nil)

      result

      expect(customer.activities.reload).to eq([created])
    end

    it 'deletes the comments on a guest order found by the email it rewrites' do
      guest_order = spree_orders(:other_placed).
                    tap { |guest| guest.update_columns(customer_id: nil, email: 'buyer@example.com') }
      Spree::Activity.create!(kind: 'comment', category: 'comments', subject: guest_order, body: 'John called from 555-0100')

      result

      expect(guest_order.activities.reload).to be_empty
    end

    it 'scrubs the personal data attached to it' do
      result
      order.reload

      expect(order.email).to eq(customer.reload.email)
      expect(order.customer_note).to be_nil
      expect(order.last_ip_address).to be_nil
    end

    it 'leaves the retained order valid for later saves' do
      result

      expect(order.reload).to be_valid
    end

    it 'scrubs the gift card recipients the buyer named' do
      gift_card = spree_products(:shirt).tap { |product| product.update!(gift_card: true) }
      line_item = Spree::LineItem.create!(order: order, variant: gift_card.default_variant, quantity: 1, price: 50)
      line_item.assign_gift_card_recipient(email: 'friend@example.com', name: 'Alex', message: 'Happy birthday!')

      result

      recipient = line_item.gift_card_recipient.reload
      expect([recipient.email, recipient.name, recipient.message]).to eq([customer.reload.email, nil, nil])
    end

    it 'redacts the address snapshot but leaves the tax jurisdiction readable' do
      ship_address = order.ship_address
      original_state = ship_address.state_code
      original_country = ship_address.country_code

      result
      ship_address.reload

      expect(ship_address.address1).to eq('Redacted')
      expect(ship_address.last_name).to eq('Redacted')
      expect(ship_address.state_code).to eq(original_state)
      expect(ship_address.country_code).to eq(original_country)
    end

    it 'leaves the snapshot readable rather than deleting it' do
      ship_address_id = order.ship_address_id

      result

      expect(Spree::Address.find_by(id: ship_address_id)).to be_present
    end

    # Changing the ship address after the parcel was arranged leaves the
    # fulfillment pointing at the old row, which is still the street it went to.
    it 'redacts the address a fulfillment kept after the order moved on' do
      shipped = spree_orders(:ready_to_ship).tap { |order| order.update!(customer: customer) }
      fulfillment = shipped.fulfillments.first
      fulfillment.update!(address_id: shipped.ship_address_id)
      stranded_id = fulfillment.address_id
      shipped.update!(ship_address: Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        address1: '999 Elsewhere'
      ))

      result

      expect(Spree::Address.find(stranded_id).address1).to eq('Redacted')
    end

    # A B2B checkout selects the company's site rather than copying it, so the
    # row belongs to the company and outlives any one employee.
    it 'leaves an address the order borrowed from its company alone' do
      company = Spree::Company.create!(name: 'Acme Corp 1', store: store)
      shared = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: company,
        address1: '1 Shared Company Way'
      )
      borrowed = spree_orders(:empty).tap { |order| order.update!(customer: customer) }
      borrowed.ship_address = shared
      borrowed.save!

      result

      expect(shared.reload.address1).to eq('1 Shared Company Way')
    end

    # Completion copies the company's site onto the order. The copy keeps its
    # owner_type so it stays addressed to a business, and belongs to no book —
    # which is what makes it this erasure's to rewrite, unlike the shared row
    # above.
    context 'with a snapshot taken from a company site' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 2', store: store) }
      let(:snapshot) do
        Spree::Address.create!(
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          label: 'Site 6',
          owner: company,
          company: 'Acme Logistics',
          address1: '14 Dock Road',
          first_name: 'Dana',
          last_name: 'Reyes',
          phone: '555-0100'
        ).
          snapshot.tap(&:save!)
      end
      let!(:order) { spree_orders(:empty).tap { |order| order.update!(customer: customer, ship_address: snapshot) } }

      it 'erases the contact the person left on it' do
        result
        snapshot.reload

        expect(snapshot.first_name).to be_nil
        expect(snapshot.last_name).to be_nil
        expect(snapshot.phone).to be_nil
      end

      # The dock and the trading name are the company's, and the merchant's
      # record of a lawful sale goes with them.
      it 'keeps where the business took delivery' do
        result
        snapshot.reload

        expect(snapshot.address1).to eq('14 Dock Road')
        expect(snapshot.company).to eq('Acme Logistics')
      end
    end

    it 'purges the carrier label, which prints the name and street' do
      shipped = spree_orders(:ready_to_ship).tap { |order| order.update!(customer: customer) }
      label = Spree::ShippingLabel.create!(
        owner: shipped.fulfillments.first,
        store: store,
        source: 'purchased',
        status: 'purchased',
        file: { io: StringIO.new("%PDF-1.4\n%label\n"), filename: 'label.pdf', content_type: 'application/pdf' }
      )
      expect(label.reload.file).to be_attached

      perform_enqueued_jobs { result }

      expect(label.reload.file).not_to be_attached
    end
  end

  describe 'saved cards' do
    let!(:card) do
      Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        customer: customer,
        name: 'Ada Lovelace'
      )
    end

    it 'erases the cardholder name' do
      result

      expect(card.reload.name).to eq('Redacted')
    end

    it 'keeps the card reachable, so a refund on a retained order still has its source' do
      result

      # Spree::Payment#source carries no with_deleted scope, so a soft-deleted
      # card reads back as nil and breaks refunds on orders that were kept.
      expect(card.reload.deleted_at).to be_nil
      expect(Spree::CreditCard.find_by(id: card.id)).to be_present
    end

    it 'keeps the digits a refund is traced by' do
      digits = card.last_digits

      result

      expect(card.reload.last_digits).to eq(digits)
    end
  end

  describe 'credentials and sessions' do
    let!(:refresh_token) do
      Spree::RefreshToken.create!(
        user: customer, token: SecureRandom.hex(16), expires_at: 1.week.from_now,
        audience: 'storefront_api', ip_address: '203.0.113.4', user_agent: 'Mozilla/5.0'
      )
    end

    it 'signs the account out everywhere' do
      expect { result }.to change { Spree::RefreshToken.where(user_id: customer.id).count }.to(0)
    end

    it 'revokes the access of apps the person connected' do
      application = store.oauth_applications.create!(name: 'Agent', redirect_uri: 'https://example.test/cb', confidential: false)
      owner = { resource_owner_type: customer.class.polymorphic_name, resource_owner_id: customer.id }
      token = Spree::OauthAccessToken.create!(application: application, scopes: 'read_products', expires_in: 3600, **owner)
      grant = Spree::OauthAccessGrant.create!(application: application, scopes: 'read_products', expires_in: 600,
                                              redirect_uri: application.redirect_uri, **owner)

      result

      expect(token.reload).to be_revoked
      expect(grant.reload).to be_revoked
    end
  end

  describe 'consent history' do
    let!(:consent) do
      Spree::ConsentRecord.create!(
        purpose: Spree::ConsentRecord::TERMS_OF_SERVICE,
        source: 'registration',
        accepted: true,
        store: store,
        owner: customer,
        email: 'buyer@example.com',
        ip_address: '203.0.113.4'
      )
    end

    it 'keeps the proof that consent was given' do
      result

      expect(consent.reload).to be_present
      expect(consent.purpose).to eq(Spree::ConsentRecord::TERMS_OF_SERVICE)
      expect(consent.recorded_at).to be_present
    end

    it 'removes the contact details attached to it' do
      result
      consent.reload

      expect(consent.email).to be_nil
      expect(consent.ip_address).to be_nil
    end
  end

  describe 'an abandoned cart' do
    let!(:cart) do
      spree_carts(:empty).tap do |record|
        record.update!(customer: customer)
        record.update_columns(email: 'buyer@example.com', last_ip_address: '203.0.113.4',
                              customer_note: 'ring the bell')
      end
    end

    it 'scrubs the personal data on it' do
      result
      cart.reload

      expect(cart.email).to eq(customer.reload.email)
      expect(cart.last_ip_address).to be_nil
      expect(cart.customer_note).to be_nil
    end

    it 'leaves the retained cart valid for later saves' do
      result

      expect(cart.reload).to be_valid
    end

    it 'erases what the shopper typed into checkout fields' do
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: store,
        key: 'gift_message',
        storefront_writable: true
      )
      cart.set_custom_field(definition, 'Happy birthday, Sam')

      result

      expect(cart.reload.custom_fields).to be_empty
    end

    it 'erases what the shopper wrote on its lines and keeps the lines' do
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
      line_item = Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, variant: spree_variants(:shirt))
      line_item.set_custom_field(definition, 'Sam')

      result

      expect(line_item.reload.custom_fields).to be_empty
    end
  end

  # A split checkout keeps its own address snapshots on the group, beside the
  # ones on each seller's order.
  describe 'a purchase order the buyer uploaded' do
    let!(:order) do
      spree_orders(:placed).tap do |placed|
        placed.update!(customer: customer)
        placed.po_document.attach(
          io: StringIO.new('%PDF-1.4 letterhead with a name and an address'),
          filename: 'po.pdf', content_type: 'application/pdf'
        )
      end
    end

    it 'removes the file, which is the buyer\'s own document' do
      expect(order.po_document).to be_attached

      result

      expect(order.reload.po_document).not_to be_attached
    end
  end

  describe 'invoice paperwork on their orders' do
    let!(:order) { spree_orders(:placed).tap { |order| order.update!(customer: customer, email: 'buyer@example.com') } }
    let!(:invoice) do
      Spree::Invoice.create!(
        order: order,
        store: store,
        issuer: Spree::BusinessEntity.create!(
          name: 'Acme Trading GmbH',
          address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
          store: store
        ),
        kind: 'invoice',
        source: 'uploaded',
        number: 'INV-2026-0001',
        issued_on: Date.current,
        currency: 'USD',
        total: 100,
        file: pdf
      )
    end
    let!(:request) do
      Spree::InvoiceRequest.create!(
        order: order,
        store: store,
        status: 'fulfilled',
        invoice: invoice,
        company_name: 'Acme GmbH',
        tax_id: 'DE123456789'
      )
    end
    let!(:buyer_document) do
      Spree::OrderDocument.create!(
        order: order,
        store: store,
        label: 'Signed purchase order',
        file: pdf,
        uploaded_by: customer,
        uploaded_by_customer: true,
        customer_visible: true
      )
    end
    let!(:staff_document) { Spree::OrderDocument.create!(order: order, store: store, label: 'Packing notes', file: pdf) }

    def pdf
      { io: StringIO.new("%PDF-1.4\n%doc\n%%EOF\n"), filename: 'document.pdf', content_type: 'application/pdf' }
    end

    it 'keeps the invoice, which the law requires the merchant to hold' do
      result

      expect(invoice.reload.file).to be_attached
      expect(invoice.number).to be_present
    end

    it 'clears the company and tax number the buyer asked for' do
      result

      expect(request.reload).to have_attributes(company_name: nil, tax_id: nil)
    end

    it "removes the buyer's own uploads and keeps the merchant's" do
      blob_id = buyer_document.file.blob.id

      perform_enqueued_jobs { result }

      expect(Spree::OrderDocument.exists?(buyer_document.id)).to be(false)
      expect(ActiveStorage::Blob.exists?(blob_id)).to be(false)
      expect(Spree::OrderDocument.exists?(staff_document.id)).to be(true)
    end
  end

  describe 'a place on a company roster' do
    let!(:membership) do
      Spree::CompanyMembership.create!(
        company: Spree::Company.create!(name: 'Acme Corp 3'),
        customer: customer
      )
    end

    it 'gives up the membership, which names the person at a small firm' do
      result

      expect(Spree::CompanyMembership.where(id: membership.id)).to be_empty
    end
  end

  # Deleting a file is not something a rollback can undo.
  describe 'when a later step fails' do
    let!(:order) do
      spree_orders(:placed).tap do |placed|
        placed.update!(customer: customer)
        placed.po_document.attach(
          io: StringIO.new('%PDF-1.4 letterhead'),
          filename: 'po.pdf', content_type: 'application/pdf'
        )
      end
    end

    before do
      allow_any_instance_of(described_class).to receive(:remove_newsletter_subscriptions).
        and_raise(ActiveRecord::Rollback)
    end

    it 'leaves the buyer\'s document where it was' do
      described_class.call(customer: customer, store: store) rescue nil

      expect(order.reload.po_document).to be_attached
    end

    it 'does not announce an erasure that did not happen' do
      expect(customer).not_to receive(:publish_event).with('customer.anonymized', anything)

      described_class.call(customer: customer, store: store) rescue nil
    end

    it 'reports the failure rather than success' do
      expect(described_class.call(customer: customer, store: store)).to be_failure
    end

    it 'leaves the person erasable' do
      described_class.call(customer: customer, store: store) rescue nil

      expect(customer.reload.anonymized_at).to be_nil
    end
  end

  it 'tells subscribers the person is anonymized, not that they still are not' do
    seen = nil
    allow(customer).to receive(:publish_event) do |name, *|
      seen = customer.anonymized_at if name == 'customer.anonymized'
    end

    result

    expect(seen).to be_present
  end

  # Data can come back onto an erased account — staff correcting a record, an
  # address added to complete an old order. Writing it is allowed, because the
  # erasure can simply be run again; refusing the write while also refusing
  # the re-run was what left it stranded.
  describe 'an account that has already been erased' do
    before { result }

    it 'takes the data back off on a second run' do
      customer.reload.update!(first_name: 'Ada', last_name: 'Lovelace')

      described_class.call(customer: customer.reload, store: store)

      expect(customer.reload.first_name).to eq('Redacted')
    end
  end

  # Checkout account creation re-homes the order's address snapshot onto the
  # new customer, so one row is both an address-book entry and what the order
  # was shipped to. The order path deliberately leaves those undeleted so a tax
  # enquiry can still read the jurisdiction off the sale.
  describe 'an address that is both in the book and on an order' do
    let!(:shared) do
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
    let!(:book_only) do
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
        address1: '9 Other Road'
      )
    end
    let!(:order) do
      spree_orders(:placed).tap do |placed|
        placed.update!(customer: customer)
        placed.update_columns(bill_address_id: shared.id, ship_address_id: shared.id)
      end
    end

    it 'keeps the one the order points at' do
      result

      expect(shared.reload.deleted_at).to be_nil
    end

    it 'still removes one that is only in the book' do
      result

      expect(book_only.reload.deleted_at).to be_present
    end

    it 'redacts both either way' do
      result

      expect([shared.reload.address1, book_only.reload.address1]).to eq(%w[Redacted Redacted])
    end
  end

  describe 'a store credit balance' do
    let!(:store_credit) do
      Spree::StoreCredit.create!(
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        customer: customer,
        store: store
      ).
        tap { |credit| credit.update_columns(memo: 'goodwill after the complaint') }
    end

    it 'keeps the money but clears the note written beside it' do
      result
      store_credit.reload

      expect(store_credit.amount).to be_present
      expect(store_credit.memo).to be_nil
    end
  end

  # A card saved during guest checkout carries no customer, so it is reachable
  # only through the payment on the order it paid for.
  describe 'a card used at guest checkout' do
    let!(:guest_order) do
      spree_orders(:placed).
        tap { |order| order.update_columns(customer_id: nil, email: 'buyer@example.com') }
    end

    let!(:card) do
      Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        name: 'Ada Lovelace'
      ).tap do |credit_card|
        credit_card.update_columns(customer_id: nil)
        Spree::Payment.create!(
          payment_method: spree_payment_methods(:credit_card),
          amount: 45.75,
          response_code: 'BGS-1',
          order: guest_order,
          source: credit_card
        )
      end
    end

    # Cards are soft-deleted, so a wallet the person emptied still holds their
    # name. The address book has no such scope, which is why only this path
    # needs to say so.
    it 'redacts a card the person removed from their wallet' do
      removed = Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        name: 'Ada Lovelace'
      )
      removed.update_columns(customer_id: customer.id, deleted_at: Time.current)

      result

      expect(removed.reload.name).to eq('Redacted')
    end

    it 'redacts a card charged against a split checkout' do
      group = Spree::OrderGroup.create!(currency: 'USD', email: 'buyer@example.com', store: store, customer: customer)
      split_card = Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        name: 'Ada Lovelace'
      )
      split_card.update_columns(customer_id: nil)
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        response_code: 'BGS-2',
        order: nil,
        order_group: group,
        source: split_card,
        amount: 0
      )

      result

      expect(split_card.reload.name).to eq('Redacted')
    end

    it 'redacts a card left on a checkout that was never finished' do
      cart = spree_carts(:empty).tap { |cart| cart.update!(customer: customer) }
      abandoned_card = Spree::CreditCard.create!(
        payment_method: spree_payment_methods(:credit_card),
        number: '4111111111111111',
        month: 12,
        year: 1.year.from_now.year,
        verification_value: 123,
        cc_type: 'visa',
        name: 'Ada Lovelace'
      )
      abandoned_card.update_columns(customer_id: nil)
      Spree::Payment.create!(
        payment_method: spree_payment_methods(:credit_card),
        response_code: 'BGS-3',
        order: nil,
        cart: cart,
        source: abandoned_card,
        amount: 0
      )

      result

      expect(abandoned_card.reload.name).to eq('Redacted')
    end

    it 'redacts the cardholder name' do
      result

      expect(card.reload.name).to eq('Redacted')
    end
  end

  describe 'a checkout split across sellers' do
    let!(:address) do
      Spree::Address.create!(
        last_name: 'Doe',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        address1: '5 Baker Street',
        first_name: 'Ada'
      )
    end
    let!(:order_group) do
      Spree::OrderGroup.create!(currency: 'USD', email: 'buyer@example.com', store: store, customer: customer).tap do |group|
        group.update_columns(bill_address_id: address.id, ship_address_id: address.id)
      end
    end

    it 'clears the merchant notes the group carries' do
      order_group.update_columns(metadata: { 'crm' => 'vip' })

      result

      expect(order_group.reload.metadata).to eq({})
    end

    it 'redacts the addresses the group holds' do
      result

      expect(address.reload.address1).to eq('Redacted')
    end
  end

  describe 'a purchase made as a guest, before the account existed' do
    let!(:guest_order) do
      spree_orders(:placed).tap do |order|
        order.update_columns(customer_id: nil, email: 'buyer@example.com',
                             last_ip_address: '203.0.113.4')
      end
    end

    it 'scrubs the order, which the account does not own' do
      result
      guest_order.reload

      expect(guest_order.email).to eq(customer.reload.email)
      expect(guest_order.last_ip_address).to be_nil
    end

    it 'erases what the shopper typed into its checkout fields' do
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: store,
        key: 'gift_message',
        storefront_writable: true
      )
      guest_order.set_custom_field(definition, 'Happy birthday, Sam')

      result

      expect(guest_order.reload.custom_fields).to be_empty
    end

    it 'redacts the address that came with it' do
      address = guest_order.ship_address

      result

      expect(address.reload.address1).to eq('Redacted')
    end

    it 'leaves another person\'s guest order alone' do
      other = spree_orders(:other_placed)
      other.update_columns(customer_id: nil, email: 'someone-else@example.com')

      result

      expect(other.reload.email).to eq('someone-else@example.com')
    end

    # An order keeps the casing the address was typed in, so the same person
    # can be recorded as both `buyer@` and `Buyer@`. Matching exactly would
    # leave the guest checkout holding their name, street and IP address.
    it 'scrubs one placed under a different casing of the same address' do
      shouted = spree_orders(:other_placed)
      shouted.update_columns(customer_id: nil, email: 'BUYER@Example.com',
                             last_ip_address: '203.0.113.4')

      result
      shouted.reload

      expect(shouted.email).to eq(customer.reload.email)
      expect(shouted.last_ip_address).to be_nil
    end

    it 'removes a newsletter sign-up stored under a different casing' do
      subscriber = Spree::NewsletterSubscriber.create!(store: store, email: 'buyer@example.com')
      subscriber.update_columns(customer_id: nil, email: 'Buyer@Example.com')

      result

      expect(Spree::NewsletterSubscriber.where(id: subscriber.id)).to be_empty
    end
  end

  describe 'traces left by guest checkout' do
    let!(:guest_subscriber) do
      Spree::NewsletterSubscriber.create!(store: store, email: 'buyer@example.com').tap do |record|
        record.update_columns(customer_id: nil)
      end
    end

    let!(:guest_consent) do
      order = spree_orders(:placed)
      Spree::ConsentRecord.create!(
        purpose: Spree::ConsentRecord::TERMS_OF_SERVICE,
        source: 'registration',
        accepted: true,
        store: store,
        owner: order,
        email: 'buyer@example.com',
        ip_address: '203.0.113.4'
      )
    end

    it 'removes a subscription made before the account existed' do
      result

      expect(Spree::NewsletterSubscriber.where(email: 'buyer@example.com')).to be_empty
    end

    it 'scrubs consent recorded against the order rather than the account' do
      result
      guest_consent.reload

      expect(guest_consent.email).to be_nil
      expect(guest_consent.ip_address).to be_nil
    end
  end

  describe 'the marketing consent it withdraws' do
    before { customer.update!(accepts_email_marketing: true) }

    it 'records the withdrawal as a consent event' do
      result

      withdrawal = Spree::ConsentRecord.where(owner: customer).
                   for_purpose(Spree::ConsentRecord::EMAIL_MARKETING).recent_first.first

      expect(withdrawal.accepted).to be(false)
      expect(withdrawal.source).to eq(Spree::ConsentRecord::ANONYMIZATION)
    end

    it 'leaves no contact detail on the row it writes' do
      result

      withdrawal = Spree::ConsentRecord.where(owner: customer).
                   for_purpose(Spree::ConsentRecord::EMAIL_MARKETING).recent_first.first

      expect(withdrawal.email).to be_nil
    end

    it 'writes nothing when there was no consent to withdraw' do
      customer.update!(accepts_email_marketing: false)

      result

      expect(Spree::ConsentRecord.where(owner: customer).
             for_purpose(Spree::ConsentRecord::EMAIL_MARKETING)).to be_empty
    end
  end

  # Each finished export is a complete copy of everything being erased, behind
  # a link that stays live for days. Leaving it would make the erasure a
  # formality.
  describe 'exports produced before the erasure' do
    let(:data_request) { Spree::DataRequest.create!(kind: 'access', store: store, customer: customer) }

    before { Spree::DataRequests::Fulfill.call(data_request: data_request) }

    it 'stops being downloadable' do
      expect { result }.to change { data_request.reload.downloadable? }.from(true).to(false)
    end

    it 'drops the token, so a link already emailed stops resolving' do
      result

      expect(data_request.reload.download_token).to be_nil
    end

    it 'keeps the record that the request was answered' do
      result

      expect(data_request.reload).to be_completed
      expect(data_request.requested_at).to be_present
    end

    it 'voids the link of a request still waiting for confirmation' do
      waiting = Spree::DataRequest.create!(
        kind: Spree::DataRequest::ACCESS,
        status: 'awaiting_confirmation',
        store: store,
        customer: customer,
        email: customer.email
      )
      token = waiting.generate_token_for(:confirmation)

      result

      expect(waiting.reload).to be_lapsed
      expect(Spree::DataRequest.find_by_token_for(:confirmation, token)).to be_nil
    end
  end

  # The access export discloses all three as this person's data, so leaving
  # them would make the two halves disagree about what the store holds. The
  # schema tripwire cannot catch these: a custom field's value lives in a
  # column called `value`.
  describe 'what the merchant recorded about them' do
    before do
      customer.tag_list = %w[vip complained-twice]
      customer.save!
      Spree::Wishlist.create!(name: 'Wishlist 1', customer: customer)
    end

    it 'removes the tags staff filed them under' do
      result

      expect(customer.reload.tag_list.to_a).to be_empty
    end

    it 'removes the lists they built' do
      result

      expect(Spree::Wishlist.where(customer_id: customer.id)).to be_empty
    end
  end

  describe 'a tax registration on the account' do
    let!(:identifier) { Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000016', owner: customer) }

    # The snapshot frozen onto an order stays, like the address beside it —
    # but the live profile copy has nothing keeping it.
    it 'is removed' do
      result

      expect(Spree::TaxIdentifier.where(id: identifier.id)).to be_empty
    end
  end

  it 'announces the erasure' do
    expect(customer).to receive(:publish_event).with('customer.anonymized', nil, hash_including(:store_id))

    described_class.call(customer: customer, store: store)
  end

  describe 'the veto hook' do
    let(:handler) { ->(workflow) { workflow.reject!('legal hold') } }

    before { Spree.hooks.register('customers.anonymize.validate', handler) }
    after { Spree.hooks.unregister('customers.anonymize.validate', handler) }

    it 'lets a host app refuse the erasure' do
      expect(result).to be_failure
      expect(customer.reload.anonymized_at).to be_nil
      expect(customer.reload.email).to eq('buyer@example.com')
    end
  end

  describe 'the after_anonymize hook' do
    let(:seen) { {} }
    let(:handler) do
      lambda do |workflow|
        seen[:original_email] = workflow.original_email
        seen[:customer_email] = workflow.customer.email
      end
    end

    before { Spree.hooks.register('customers.anonymize.after_anonymize', handler) }
    after { Spree.hooks.unregister('customers.anonymize.after_anonymize', handler) }

    it 'gives handlers the address from before the erasure' do
      result

      expect(seen[:original_email]).to eq('buyer@example.com')
      expect(seen[:customer_email]).to end_with("@#{described_class::REDACTED_DOMAIN}")
    end
  end
end
