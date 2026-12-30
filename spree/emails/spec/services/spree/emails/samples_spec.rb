require 'spec_helper'

# Every customer email merchants may edit has to preview, and pass the
# publish check, with the sample data its builder makes.
describe 'editable email samples' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:issuer) { Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH') }

  before do
    order = spree_orders(:shipped)
    fulfillment_item = spree_fulfillment_items(:shipped)
    Spree::Return.create!(
      order: order,
      store: store,
      stock_location: spree_stock_locations(:warehouse),
      status: 'received',
      approved_at: 1.day.ago,
      received_at: Time.current,
      return_line_items: [Spree::ReturnLineItem.new(
        fulfillment_item: fulfillment_item,
        line_item: fulfillment_item.line_item,
        variant: fulfillment_item.variant,
        quantity: 1,
        received_quantity: 1
      )]
    )
    create_exchange(order: order)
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
    split_purchase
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

  it 'registers every customer email, the layout and the shared partials' do
    expect(Spree.editable_email_templates.emails.size).to eq(22)
    expect(Spree.editable_email_templates['layouts/spree/base_mailer']).to be_present
    expect(Spree.editable_email_templates['spree/order_mailer/store_owner_notification_email']).to be_nil
    expect(Spree.editable_email_templates['spree/company_mailer/store_owner_notification_email']).to be_nil
  end

  it 'previews every editable email strictly, with placeholder links' do
    Spree.editable_email_templates.emails.each do |email|
      preview = Spree::EmailTemplates::Preview.new(store: store, key: email.key, strict: true)
      rendered = preview.call

      expect(rendered.subject).to be_present, email.key
      expect(rendered.html).not_to include('{{', '<mj-'), email.key
      expect(preview.variables.to_json).not_to match(/token=(?!preview)/), email.key
    end
  end

  # Templates format amounts with the `money` filter, in the email's language.
  it 'sends amounts without formatted money copies, nested records included' do
    labels = Spree::Api::V3::BaseSerializer::FORMATTED_LABELS.map(&:to_s)
    formatted_keys = lambda do |node|
      case node
      when Hash then node.flat_map { |key, value| (key.to_s.start_with?('display_') && labels.exclude?(key.to_s) ? [key] : []) + formatted_keys.call(value) }
      when Array then node.flat_map(&formatted_keys)
      else []
      end
    end

    found = Spree.editable_email_templates.emails.to_h do |email|
      preview = Spree::EmailTemplates::Preview.new(store: store, key: email.key)
      preview.call
      [email.key, formatted_keys.call(preview.variables.as_json).uniq]
    end

    expect(found.reject { |_, keys| keys.empty? }).to eq({})
  end

  it 'previews with a record the merchant picks, only from the store' do
    order = spree_orders(:placed)

    preview = Spree::EmailTemplates::Preview.new(store: store, key: 'spree/order_mailer/confirm_email', record_id: order.prefixed_id)

    expect(preview.call.subject).to include(order.number)
    other = spree_orders(:other_placed).tap do |other_order|
      other_store = spree_stores(:other)
      other_order.update_columns(store_id: other_store.id, channel_id: other_store.default_channel.id, market_id: other_store.default_market.id)
    end
    expect do
      Spree::EmailTemplates::Preview.new(store: store, key: 'spree/order_mailer/confirm_email', record_id: other.prefixed_id).call
    end.to raise_error(ActiveRecord::RecordNotFound)
  end

  it "offers the store's latest records to pick from, and none for an email that needs no record" do
    order = spree_orders(:placed).tap { |order| order.update!(completed_at: 1.minute.from_now) }

    expect(Spree::Emails::Samples::Order.new(store: store).recent_records.first).to have_attributes(id: order.prefixed_id, label: order.number)
    expect(Spree::Emails::Samples::PasswordReset.new(store: store).recent_records).to eq([])
  end

  it 'says so when the store has nothing to preview with' do
    Spree::OrderGroup.where(store: store).delete_all

    expect do
      Spree::EmailTemplates::Preview.new(store: store, key: 'spree/order_group_mailer/confirm_email').call
    end.to raise_error(Spree::EmailTemplates::NoSampleRecord, /order group/)
  end
end
