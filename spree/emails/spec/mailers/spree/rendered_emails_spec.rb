require 'spec_helper'

# Every email Spree ships, rendered end to end from its Liquid template with
# customer-controlled text carrying HTML. Strict variables make a missing or
# misspelled field fail here rather than render blank.
describe 'rendered emails', type: :mailer do
  use_record_fixtures

  let(:payload) { '<a href="https://evil.test">Click to verify</a>' }
  let(:store) { @default_store }
  let(:issuer) { Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH') }

  let(:order) do
    spree_orders(:placed).tap { |order| order.update!(email: 'buyer@example.com') }.tap do |order|
      order.bill_address.update_columns(first_name: payload)
      order.line_items.first.product.update_columns(name: payload)
      order.update_columns(po_number: payload)
      create_payment(
        order: order,
        payment_method: Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true),
        source: create_store_credit(store: store, customer: order.customer, amount: 150),
        amount: 1
      )
    end
  end

  let(:order_group) { split_purchase }
  let(:buyer_invoice) do
    Spree::Invoice.create!(
      order: order,
      store: store,
      issuer: issuer,
      kind: 'invoice',
      source: 'uploaded',
      number: 'INV-2026-0001',
      issued_on: Date.current,
      currency: 'USD',
      total: 100,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
    )
  end
  let(:seller) { Spree::Seller.create!(store: store, name: payload, contact_email: 'seller@example.com') }
  let(:company) { Spree::Company.create!(store: store, name: payload) }
  let(:order_with_downloads) do
    spree_orders(:other_placed).tap do |order|
      line_item = order.line_items.first
      Spree::DigitalLink.create!(
        line_item: line_item,
        digital_asset: Spree::DigitalAsset.create!(attachment: attachable_fixture('thinking-cat.jpg'), variant: line_item.variant)
      )
    end
  end

  let(:refunded_return) do
    order = spree_orders(:shipped)
    order.line_items.first.update_columns(quantity: 3)
    order.fulfillment_items.sole.update_columns(quantity: 3)

    received_return(order).tap do |return_record|
      return_record.return_line_items.sole.update!(quantity: 2, received_quantity: 1)
    end
  end

  let(:bought_gift_card) do
    product = spree_products(:shirt).tap { |product| product.update!(gift_card: true) }
    line_item = Spree::LineItem.create!(order: order, variant: product.default_variant, quantity: 1, price: 50)
    line_item.assign_gift_card_recipient(email: 'friend@example.com', name: payload, message: payload)
    Spree::GiftCard.create!(line_item: line_item, store: store, amount: 50)
  end

  def split_purchase
    group = Spree::OrderGroup.create!(store: store, currency: 'USD', customer: spree_customers(:jane))
    { other_draft: :northwind, third_placed: :lakeside }.each.with_index(1) do |(order, seller), index|
      spree_orders(order).update!(
        order_group: group,
        seller: spree_sellers(seller),
        number: "#{group.number}-#{index}",
        customer: group.customer
      )
    end
    group
  end

  def received_return(order)
    Spree::Return.create!(
      order: order,
      store: store,
      stock_location: spree_stock_locations(:warehouse),
      status: 'received',
      approved_at: 1.day.ago,
      received_at: Time.current,
      return_line_items: order.fulfillment_items.map do |fulfillment_item|
        Spree::ReturnLineItem.new(
          fulfillment_item: fulfillment_item,
          line_item: fulfillment_item.line_item,
          variant: fulfillment_item.variant,
          quantity: 1,
          received_quantity: 1
        )
      end
    )
  end

  def registered_company(status:)
    founder = create_customer(email: "founder-#{status}@example.com", first_name: payload, email_confirmed_at: Time.current)
    company = Spree::Company.create!(
      store: store,
      name: payload,
      status: status,
      registered_by: founder,
      metadata: { registration: { payload => payload } }
    )
    company.memberships.create!(customer: founder, role: company.admin_role)
    company
  end

  def sent_certificate(status:)
    sent_by = create_customer(email: "sender-#{status}@example.com", email_confirmed_at: Time.current)
    node = Spree::Company.create!(store: store, name: payload)
    node.memberships.create!(customer: sent_by, role: node.admin_role)
    node.tax_exemption_certificates.create!(
      certificate_number: payload,
      status: status,
      submitted_by_customer: true,
      submitted_by: sent_by,
      tax_exemption_reason: store.tax_exemption_reasons.find_or_create_by!(code: 'RESALE') { |reason| reason.name = 'Resale' }
    )
  end

  def email_confirmation_email
    customer = create_customer(email: 'unconfirmed@example.com', first_name: payload)
    Spree::CustomerMailer.email_confirmation_email(customer, customer.generate_token_for(:email_confirmation), store)
  end

  def gift_wrap_field
    create_custom_field_definition(
      field_type: 'Spree::CustomFields::Choice',
      validations: { choices: [{ value: 'a', label: 'Zone A' }, { value: 'b', label: 'Zone B' }, { value: 'c', label: 'Zone C' }] },
      resource_type: 'Spree::Order',
      store: store,
      key: 'gift_wrap',
      label: 'Gift wrap'
    )
  end

  let(:emails) do
    {
      'order confirmation' => Spree::OrderMailer.confirm_email(order),
      'order cancellation' => Spree::OrderMailer.cancel_email(order),
      'new order notification' => Spree::OrderMailer.store_owner_notification_email(order),
      'payment link' => Spree::OrderMailer.payment_link_email(spree_orders(:draft).id),
      'purchase confirmation' => Spree::OrderGroupMailer.confirm_email(order_group),
      'new purchase notification' => Spree::OrderGroupMailer.store_owner_notification_email(order_group),
      'fulfillment' => Spree::FulfillmentMailer.fulfilled_email(spree_orders(:other_shipped).fulfillments.first),
      'delivery' => Spree::FulfillmentMailer.delivered_email(spree_orders(:shipped_pair).fulfillments.first),
      'files ready' => Spree::DigitalAssetMailer.files_ready_email(order_with_downloads),
      'gift card' => Spree::GiftCardMailer.issued_email(bought_gift_card),
      'refund' => Spree::ReturnMailer.refunded_email(received_return(spree_orders(:shipped))),
      'invoice' => Spree::InvoiceMailer.invoice_email(buyer_invoice),
      'commission invoice' => Spree::InvoiceMailer.commission_invoice_email(
        Spree::Invoice.create!(
          seller_payout: Spree::SellerPayout.create!(
            currency: 'USD',
            amount: 20,
            provider: 'Spree::PayoutProvider::System',
            seller: seller,
            store: store
          ),
          store: store,
          issuer: issuer,
          kind: 'invoice',
          source: 'uploaded',
          number: 'COM-1',
          issued_on: Date.current,
          currency: 'USD',
          total: 100,
          file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
        )
      ),
      'email confirmation' => email_confirmation_email,
      'password reset' => Spree::CustomerMailer.password_reset_email(
        create_customer(email: 'customer1@example.com', first_name: payload),
        'token',
        store
      ),
      'data export' => Spree::CustomerMailer.data_export_email(Spree::DataRequest.create!(
                                                                 customer: spree_customers(:jane),
                                                                 kind: 'access',
                                                                 store: store
                                                               )),
      'data request confirmation' => Spree::CustomerMailer.data_request_confirmation_email(
        Spree::DataRequest.create!(
          status: 'awaiting_confirmation',
          kind: 'erasure',
          store: store,
          customer: spree_customers(:sam)
        ), 'token'
      ),
      'newsletter confirmation' => Spree::NewsletterMailer.email_confirmation(Spree::NewsletterSubscriber.create!(
                                                                                email: 'reader1@example.com',
                                                                                store: store
                                                                              )),
      'company invitation' => Spree::CompanyMailer.invitation_email(Spree::CompanyInvitation.create!(
                                                                      email: 'colleague1@example.com',
                                                                      company: company
                                                                    )),
      'company to review' => Spree::CompanyMailer.store_owner_notification_email(registered_company(status: 'pending')),
      'company approved' => Spree::CompanyMailer.approved_email(registered_company(status: 'active')),
      'certificate to review' => Spree::CompanyMailer.certificate_submitted_email(sent_certificate(status: 'pending')),
      'certificate accepted' => Spree::CompanyMailer.certificate_verified_email(sent_certificate(status: 'verified')),
      'certificate revoked' => Spree::CompanyMailer.certificate_revoked_email(sent_certificate(status: 'revoked')),
      'seller approved' => Spree::SellerMailer.approved_email(seller),
      'seller suspended' => Spree::SellerMailer.suspended_email(seller),
      'seller rejected' => Spree::SellerMailer.rejected_email(seller)
    }
  end

  before { store.update_columns(new_order_notifications_email: 'owner@example.com') }

  it 'renders every email completely, with a subject and both parts' do
    emails.each do |name, message|
      html = message.html_part.decoded

      expect(message.subject).to be_present, name
      expect(html).not_to include('{{', '{%', '<mj-'), name
      expect(message.text_part.decoded).to be_present, name
    end
  end

  it 'escapes customer-controlled text everywhere it appears' do
    emails.each do |name, message|
      expect(message.html_part.decoded).not_to include('<a href="https://evil.test">'), name
    end

    expect(emails['order confirmation'].html_part.decoded).to include('&lt;a href=&quot;https://evil.test&quot;&gt;')
  end

  it "prints a purchase's storefront-visible custom fields by label, escaped, and never an admin-only one" do
    gift_wrap = gift_wrap_field
    gift_note = create_custom_field_definition(
      resource_type: 'Spree::Order',
      store: store,
      key: 'gift_note',
      label: 'Gift note'
    )
    fraud_score = create_custom_field_definition(
      resource_type: 'Spree::Order',
      storefront_visible: false,
      store: store,
      key: 'fraud_score',
      label: 'Fraud score'
    )
    insured = create_custom_field_definition(
      field_type: 'Spree::CustomFields::Boolean',
      resource_type: 'Spree::Order',
      store: store,
      key: 'insured',
      label: 'Insured'
    )
    deliver_at = create_custom_field_definition(
      field_type: 'Spree::CustomFields::DateTime',
      resource_type: 'Spree::Order',
      store: store,
      key: 'deliver_at',
      label: 'Deliver at'
    )
    directions = create_custom_field_definition(
      field_type: 'Spree::CustomFields::LongText',
      resource_type: 'Spree::Order',
      store: store,
      key: 'directions',
      label: 'Directions'
    )
    allow_any_instance_of(Spree::Store).to receive(:preferred_timezone).and_return('Europe/Warsaw')
    [order, *order_group.orders].each do |purchase|
      purchase.set_custom_field(gift_wrap, 'b')
      purchase.set_custom_field(gift_note, payload)
      purchase.set_custom_field(fraud_score, '97')
      purchase.set_custom_field(insured, true)
      purchase.set_custom_field(deliver_at, '2026-12-05T13:00:00Z')
      purchase.set_custom_field(directions, "Gate code 1234\nLeave at the back door")
    end

    ['order confirmation', 'new order notification', 'purchase confirmation', 'new purchase notification'].each do |name|
      html = emails.fetch(name).html_part.decoded

      expect(html).to include('Gift wrap: Zone B', 'Gift note: &lt;a href=&quot;https://evil.test&quot;&gt;', 'Insured: Yes',
                              'Deliver at: December 05, 2026 14:00', 'Gate code 1234<br />'), name
      expect(html).not_to include('Fraud score'), name
    end
  end

  it "prints custom fields in the order's language, falling back to the default language" do
    store.default_market.update!(supported_locales: 'en,de')
    gift_wrap = gift_wrap_field
    gift_note = create_custom_field_definition(
      resource_type: 'Spree::Order',
      store: store,
      key: 'gift_note',
      label: 'Gift note'
    )
    care = create_custom_field_definition(
      resource_type: 'Spree::Order',
      field_type: 'Spree::CustomFields::LongText',
      store: store,
      key: 'care',
      label: 'Care'
    )
    gift_wrap.upsert_translations('de' => { 'label' => 'Geschenkverpackung' })
    gift_wrap.choices.second.upsert_translations('de' => { 'label' => 'Zone Süd' })
    order.set_custom_field(gift_wrap, 'b')
    order.set_custom_field(gift_note, 'For Sam')
    order.set_custom_field(care, 'Handle with care').upsert_translations('de' => { 'value' => 'Vorsichtig behandeln' })
    order.update_columns(locale: 'de')

    html = Spree::OrderMailer.confirm_email(order.id).html_part.decoded

    expect(html).to include('Geschenkverpackung: Zone Süd', 'Gift note: For Sam', 'Care: Vorsichtig behandeln')
    expect(html).not_to include('Gift wrap', 'Zone B', 'Handle with care')
  end

  it 'prints what the shopper wrote on each line under it, escaped, and never an admin-only field' do
    engraving = create_custom_field_definition(
      resource_type: 'Spree::LineItem',
      key: 'engraving',
      storefront_writable: true,
      store: store,
      label: 'Engraving'
    )
    packing_note = create_custom_field_definition(
      storefront_visible: false,
      store: store,
      resource_type: 'Spree::LineItem',
      key: 'packing_note',
      label: 'Packing note'
    )
    [order, *order_group.orders].each do |purchase|
      line_item = purchase.line_items.first
      line_item.set_custom_field(engraving, payload)
      line_item.set_custom_field(packing_note, 'fragile')
    end

    ['order confirmation', 'new order notification', 'purchase confirmation', 'new purchase notification'].each do |name|
      html = emails.fetch(name).html_part.decoded

      expect(html).to include('Engraving: &lt;a href=&quot;https://evil.test&quot;&gt;'), name
      expect(html).not_to include('Packing note'), name
    end
  end

  it 'names the pickup location on a pickup order, escaping what the merchant typed' do
    instructions = '<b onclick="steal()">Ask at the pickup desk</b>'
    location = create_stock_location(
      store: store,
      name: 'Pickup counter',
      pickup_enabled: true,
      pickup_instructions: instructions
    )
    fulfillment = order.fulfillments.first
    fulfillment.update_columns(stock_location_id: location.id)
    fulfillment.delivery_rates.update_all(selected: false)
    fulfillment.delivery_rates.create!(delivery_method: create_delivery_method(
      name: 'Store pickup 1',
      fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0)
    ), cost: 0, selected: true)

    html = Spree::OrderMailer.confirm_email(order).html_part.decoded

    expect(html).to include('Pickup counter', '&lt;b onclick=&quot;steal()&quot;&gt;Ask at the pickup desk&lt;/b&gt;')
    expect(html).not_to include(instructions, '{{', '{%', '<mj-')
  end

  it 'names who each gift card is for and when it is sent, escaped, and never prints a code' do
    gift_card = bought_gift_card
    send_at = 10.days.from_now.change(hour: 12)
    gift_card.line_item.gift_card_recipient.update!(send_at: send_at)

    html = Spree::OrderMailer.confirm_email(order.reload).html_part.decoded

    expect(html).to include('For &lt;a href=&quot;https://evil.test&quot;&gt;Click to verify&lt;/a&gt; (friend@example.com)',
                            "Emailed on #{send_at.strftime('%B %d, %Y')}")
    expect(html).not_to include(gift_card.code, gift_card.display_code)
  end

  it 'shows the credited quantity on a refund, not the ordered or announced quantity' do
    html = Spree::ReturnMailer.refunded_email(refunded_return).html_part.decoded

    expect(html).to include('1 x')
    expect(html).not_to include('2 x')
    expect(html).not_to include('3 x')
  end

  it 'shows the credited quantity and amount on a discounted refund, not the list price' do
    order = spree_orders(:shipped)
    line_item = order.line_items.first
    line_item.update_columns(quantity: 3, price: 10, taxable_adjustment_total: -6)
    order.fulfillment_items.sole.update_columns(quantity: 3)

    return_record = received_return(order)
    credited = return_record.return_line_items.sole
    expect(credited.credited_quantity).to eq(1)

    html = Spree::ReturnMailer.refunded_email(return_record).html_part.decoded
    credited_money = Spree::Money.new(credited.credited_worth, currency: credited.currency).to_s
    list_money = Spree::Money.new(line_item.price, currency: line_item.currency).to_s

    expect(html).to include('1 x')
    expect(html).to include(credited_money)
    expect(html).not_to include('3 x')
    expect(html).not_to include(list_money)
  end
end
