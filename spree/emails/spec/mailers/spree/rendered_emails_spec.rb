require 'spec_helper'

# Every email Spree ships, rendered end to end from its Liquid template with
# customer-controlled text carrying HTML. Strict variables make a missing or
# misspelled field fail here rather than render blank.
describe 'rendered emails', type: :mailer do
  let(:payload) { '<a href="https://evil.test">Click to verify</a>' }
  let(:store) { @default_store }

  let(:order) do
    create(:completed_order_with_totals, store: store, email: 'buyer@example.com').tap do |order|
      order.bill_address.update_columns(first_name: payload)
      order.line_items.first.product.update_columns(name: payload)
      order.update_columns(po_number: payload)
      create(:store_credit_payment, order: order, amount: 1)
    end
  end

  let(:order_group) { create(:order_group, :with_parcels, store: store, sellers_count: 2) }
  let(:seller) { create(:seller, store: store, name: payload, contact_email: 'seller@example.com') }
  let(:company) { create(:company, store: store, name: payload) }
  let(:order_with_downloads) do
    create(:completed_order_with_totals, store: store).tap do |order|
      line_item = order.line_items.first
      create(:digital_link, line_item: line_item, digital_asset: create(:digital_asset, variant: line_item.variant))
    end
  end

  let(:refunded_return) do
    order = create(:shipped_order, store: store)
    order.line_items.first.update_columns(quantity: 3)
    order.fulfillment_items.sole.update_columns(quantity: 3)

    create(:received_return, order: order, store: store).tap do |return_record|
      return_record.return_line_items.sole.update!(quantity: 2, received_quantity: 1)
    end
  end

  let(:bought_gift_card) do
    line_item = create(:line_item, order: order, product: create(:gift_card_product, store: store))
    line_item.assign_gift_card_recipient(email: 'friend@example.com', name: payload, message: payload)
    create(:gift_card, line_item: line_item, store: store, amount: 50)
  end

  let(:emails) do
    {
      'order confirmation' => Spree::OrderMailer.confirm_email(order),
      'order cancellation' => Spree::OrderMailer.cancel_email(order),
      'new order notification' => Spree::OrderMailer.store_owner_notification_email(order),
      'payment link' => Spree::OrderMailer.payment_link_email(create(:order_with_line_items, store: store).id),
      'purchase confirmation' => Spree::OrderGroupMailer.confirm_email(order_group),
      'new purchase notification' => Spree::OrderGroupMailer.store_owner_notification_email(order_group),
      'fulfillment' => Spree::FulfillmentMailer.fulfilled_email(create(:shipped_order, store: store).fulfillments.first),
      'delivery' => Spree::FulfillmentMailer.delivered_email(create(:shipped_order, store: store).fulfillments.first),
      'files ready' => Spree::DigitalAssetMailer.files_ready_email(order_with_downloads),
      'gift card' => Spree::GiftCardMailer.issued_email(bought_gift_card),
      'refund' => Spree::ReturnMailer.refunded_email(create(:received_return, store: store)),
      'invoice' => Spree::InvoiceMailer.invoice_email(create(:invoice, order: order)),
      'commission invoice' => Spree::InvoiceMailer.commission_invoice_email(
        create(:invoice, :commission, seller_payout: create(:seller_payout, seller: seller, store: store))
      ),
      'password reset' => Spree::CustomerMailer.password_reset_email(create(:user, first_name: payload), 'token', store),
      'email changed' => Spree::CustomerMailer.email_changed_email(create(:user, first_name: payload), 'previous@example.com', store),
      'data export' => Spree::CustomerMailer.data_export_email(create(:data_request, store: store)),
      'data request confirmation' => Spree::CustomerMailer.data_request_confirmation_email(
        create(:data_request, :erasure, :awaiting_confirmation, store: store), 'token'
      ),
      'newsletter confirmation' => Spree::NewsletterMailer.email_confirmation(create(:newsletter_subscriber, store: store)),
      'company invitation' => Spree::CompanyMailer.invitation_email(create(:company_invitation, company: company)),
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
    gift_wrap = create(:custom_field_definition, :choice_field, :for_order, store: store, key: 'gift_wrap', label: 'Gift wrap')
    gift_note = create(:custom_field_definition, :for_order, store: store, key: 'gift_note', label: 'Gift note')
    fraud_score = create(:custom_field_definition, :for_order, :admin_only, store: store, key: 'fraud_score', label: 'Fraud score')
    insured = create(:custom_field_definition, :boolean_field, :for_order, store: store, key: 'insured', label: 'Insured')
    deliver_at = create(:custom_field_definition, :date_time_field, :for_order, store: store, key: 'deliver_at', label: 'Deliver at')
    directions = create(:custom_field_definition, :long_text_field, :for_order, store: store, key: 'directions', label: 'Directions')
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
    gift_wrap = create(:custom_field_definition, :choice_field, :for_order, store: store, key: 'gift_wrap', label: 'Gift wrap')
    gift_note = create(:custom_field_definition, :for_order, store: store, key: 'gift_note', label: 'Gift note')
    care = create(:custom_field_definition, :for_order, :long_text_field, store: store, key: 'care', label: 'Care')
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
    engraving = create(:custom_field_definition, :for_line_item, store: store, label: 'Engraving')
    packing_note = create(:custom_field_definition, :admin_only, store: store, resource_type: 'Spree::LineItem', key: 'packing_note',
                                                                 label: 'Packing note')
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
    location = create(:stock_location, store: store, name: 'Pickup counter', pickup_enabled: true,
                                       pickup_instructions: instructions)
    fulfillment = order.fulfillments.first
    fulfillment.update_columns(stock_location_id: location.id)
    fulfillment.delivery_rates.update_all(selected: false)
    fulfillment.delivery_rates.create!(delivery_method: create(:pickup_delivery_method), cost: 0, selected: true)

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
    order = create(:shipped_order, store: store)
    line_item = order.line_items.first
    line_item.update_columns(quantity: 3, price: 10, taxable_adjustment_total: -6)
    order.fulfillment_items.sole.update_columns(quantity: 3)

    return_record = create(:received_return, order: order, store: store)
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
