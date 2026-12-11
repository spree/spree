require 'spec_helper'
require 'email_spec'

describe Spree::OrderGroupMailer, type: :mailer do
  include EmailSpec::Helpers
  include EmailSpec::Matchers

  let!(:store) { @default_store }
  let(:group) do
    create(:order_group, :with_parcels, store: store, sellers_count: 2, email: 'buyer@example.com')
  end

  def parts_of(message)
    [message.html_part.body.to_s, message.text_part.body.to_s]
  end

  describe '#confirm_email' do
    it 'goes to the address the purchase was made with' do
      expect(described_class.confirm_email(group).to).to eq(['buyer@example.com'])
    end

    # The number the customer saw at checkout. A child's number (R1001-1) is
    # one seller's share of it, and quoting that is how the old email managed
    # to describe a fraction of the purchase.
    it 'names the purchase, not one of its orders' do
      message = described_class.confirm_email(group)

      expect(message.subject).to include("##{group.number}")
      expect(message.subject).not_to include("##{group.number}-1")
    end

    it 'lists every item the customer bought' do
      parts_of(described_class.confirm_email(group)).each do |body|
        group.line_items.each { |line_item| expect(body).to include(line_item.name) }
      end
    end

    it 'states the total actually paid' do
      parts_of(described_class.confirm_email(group)).each do |body|
        expect(body).to include(group.display_total.to_s)
      end
    end

    it 'takes store credit off on its own row, so the rows add up to the total' do
      store_credit = create(:store_credit, store: store, customer: group.customer, amount: 1)
      create(:store_credit_payment, order: nil, order_group: group, source: store_credit, amount: 1)

      parts_of(described_class.confirm_email(group)).each do |body|
        text = ActionView::Base.full_sanitizer.sanitize(body).squish
        expect(text).to match(/#{Regexp.escape(I18n.t('spree.store_credit_name'))}\s*-\$1\.00/)
        expect(text).to include(group.display_total_minus_store_credits.to_s)
      end
    end

    it 'names who sold what' do
      parts_of(described_class.confirm_email(group)).each do |body|
        group.sellers.each { |seller| expect(body).to include(seller.name) }
      end
    end

    it 'accepts an id as readily as the record' do
      expect(Spree::OrderGroup).to receive(:find).with(group.id).and_return(group)

      described_class.confirm_email(group.id).message
    end

    it 'says where to collect a parcel picked up from a seller' do
      fulfillment = group.orders.first.fulfillments.first
      fulfillment.stock_location.update!(name: 'Pickup counter', address1: '12 Market Street', pickup_enabled: true,
                                         pickup_instructions: 'Ring the bell at the side door.')
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(create(:pickup_delivery_method), true)

      parts_of(described_class.confirm_email(group)).each do |body|
        expect(body).to include('Pickup location', 'Pickup counter', '12 Market Street', 'Ring the bell at the side door.')
      end
    end

    it 'names the counter the customer chose for a parcel shipped to it from a warehouse' do
      counter = create(:stock_location, name: 'Brooklyn counter', pickup_enabled: true, pickup_stock_policy: 'any')
      group.orders.each { |order| order.update_columns(preferred_stock_location_id: counter.id) }
      fulfillment = group.orders.first.fulfillments.first
      fulfillment.stock_location.update!(name: 'Back warehouse', pickup_enabled: false)
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(create(:pickup_delivery_method), true)

      parts_of(described_class.confirm_email(group)).each do |body|
        expect(body).to include('Pickup location', 'Brooklyn counter')
        expect(body).not_to include('Back warehouse')
      end
    end

    it 'names no pickup location for a pickup parcel that was canceled' do
      fulfillment = group.orders.first.fulfillments.first
      fulfillment.stock_location.update!(name: 'Pickup counter', pickup_enabled: true)
      fulfillment.delivery_rates.destroy_all
      fulfillment.add_delivery_method(create(:pickup_delivery_method), true)
      fulfillment.update_columns(status: 'canceled')

      parts_of(described_class.confirm_email(group)).each do |body|
        expect(body).not_to include('Pickup location')
      end
    end

    it 'names no pickup location when every parcel is shipped' do
      parts_of(described_class.confirm_email(group)).each { |body| expect(body).not_to include('Pickup location') }
    end

    it 'prefixes a re-send so the customer knows it is not a second purchase' do
      expect(described_class.confirm_email(group, true).subject).to include('[Resend]')
    end

    # BaseMailer#current_store memoizes off @order, which a group never sets —
    # left to the fallback this would be the default store's branding.
    it 'is sent by the store the purchase was made in' do
      other_store = create(:store, name: 'Second Store', url: 'other.example.com')
      other_group = create(:order_group, :with_parcels, store: other_store, sellers_count: 2)

      expect(described_class.confirm_email(other_group).subject).to start_with('Second Store')
    end

    describe 'the deliveries it promises' do
      it 'describes one per parcel when sellers ship their own goods' do
        parts_of(described_class.confirm_email(group)).each do |body|
          expect(body).to include('Delivery 1 of 2')
          expect(body).to include('Delivery 2 of 2')
        end
      end

      it 'says how many to expect' do
        expect(described_class.confirm_email(group).text_part.body.to_s).
          to include('arriving in 2 separate deliveries')
      end

      # Several sellers out of one warehouse is one box. Counting orders here
      # would promise deliveries that never arrive.
      it 'describes one delivery when the split merely divided a parcel' do
        shared = create(:order_group, :with_parcels, store: store, sellers_count: 3,
                                                     shared_stock_location: true)

        parts_of(described_class.confirm_email(shared)).each do |body|
          expect(body).to include('Delivery')
          expect(body).not_to include('Delivery 1 of')
        end
      end

      it 'does not promise separate deliveries for a single parcel' do
        shared = create(:order_group, :with_parcels, store: store, sellers_count: 2,
                                                     shared_stock_location: true)

        expect(described_class.confirm_email(shared).text_part.body.to_s).
          not_to include('separate deliveries')
      end

      it 'charges for each parcel once' do
        message = described_class.confirm_email(group)
        quoted = group.fulfillment_groups.sum { |parcel| parcel.cost }

        expect(quoted).to eq(group.delivery_total)
        expect(message.text_part.body.to_s).to include(group.display_delivery_total.to_s)
      end

      # A freight parcel awaiting its forwarder's quote costs zero for now;
      # calling that free is what the email must never do.
      it 'says a parcel awaiting a quote is quoted after review' do
        group.orders.first.fulfillments.first.selected_delivery_rate.update_columns(unpriced: true)

        parts_of(described_class.confirm_email(group.reload)).each do |body|
          expect(body).to include('Quoted after review')
        end
      end
    end

    # SplitBySeller apportions an order-level fee into one row per child, all
    # carrying the same label — so a $12 handling fee on a three-seller
    # checkout is three rows of $4 in the database and one charge to the
    # customer.
    describe 'a fee the split apportioned across the children' do
      before do
        group.orders.each { |order| create(:fee, order: order, amount: 4, label: 'Handling fee') }
        group.reload
      end

      it 'charges for it once, at what it came to' do
        parts_of(described_class.confirm_email(group)).each do |body|
          expect(body.scan('Handling fee').size).to eq(1)
          expect(body).to include('$8.00')
        end
      end
    end

    describe 'a line packed from two warehouses' do
      before do
        order = group.orders.first
        line_item = order.line_items.first
        line_item.update_columns(quantity: 3)
        order.fulfillments.sole.fulfillment_items.sole.update_columns(quantity: 2)
        overflow = create(:fulfillment, order: order, stock_location: create(:stock_location, name: 'Overflow'), tracking: nil)
        overflow.fulfillment_items.destroy_all
        overflow.fulfillment_items.create!(
          order_id: order.id, variant_id: line_item.variant_id, line_item_id: line_item.id, quantity: 1
        )
        group.reload
      end

      # The line is in both parcels; its own quantity describes the order.
      it 'tells each parcel what it carries rather than what was ordered' do
        text = described_class.confirm_email(group).text_part.body.to_s

        expect(text).to include('2 x')
        expect(text).to include('1 x')
        expect(text).not_to include('3 x')
      end
    end

    describe 'goods that ship in no parcel' do
      before do
        digital_order = create(:order, store: store, order_group: group)
        create(:line_item, order: digital_order)
        group.reload
      end

      it 'still lists them, under their own heading' do
        parts_of(described_class.confirm_email(group)).each do |body|
          expect(body).to include('Nothing to ship')
          expect(body).to include(group.unfulfilled_line_items.first.name)
        end
      end
    end

    describe 'a buyer who gave a purchase order number' do
      before { group.orders.each { |order| order.update_columns(po_number: 'PO-4471') } }

      it 'reconciles against it in both parts' do
        parts_of(described_class.confirm_email(group.reload)).each do |body|
          expect(body).to include('PO-4471')
        end
      end
    end

    # Spree::Money#to_html turns the first space into &nbsp;, which is right in
    # the HTML part and prints the raw entity in the text one. Invisible in
    # USD, where nothing is formatted with a space.
    it 'writes money as plain text in the text part' do
      krona_store = create(:store, name: 'Krona Store', url: 'krona.example.com',
                                   default_currency: 'SEK', supported_currencies: 'SEK')
      krona = create(:order_group, :with_parcels, store: krona_store, sellers_count: 2, currency: 'SEK')

      text = described_class.confirm_email(krona).text_part.body.to_s

      expect(text).to include(krona.display_delivery_total.to_s)
      expect(text).not_to include('&nbsp;')
    end

    it 'renders in the locale the purchase was made in' do
      I18n.backend.store_translations(
        :'pt-BR', spree: { order_group_mailer: { confirm_email: { subject: 'Confirmação de Pedido' } } }
      )
      group.orders.each { |order| order.update_columns(locale: 'pt-BR') }

      expect(described_class.confirm_email(group.reload).subject).to include('Confirmação de Pedido')
    end
  end

  describe '#store_owner_notification_email' do
    before { store.update!(new_order_notifications_email: 'owner@example.com') }

    it 'goes to the address the store nominated' do
      expect(described_class.store_owner_notification_email(group).to).to eq(['owner@example.com'])
    end

    it 'describes the whole purchase' do
      parts_of(described_class.store_owner_notification_email(group)).each do |body|
        expect(body).to include(group.number)
        group.line_items.each { |line_item| expect(body).to include(line_item.name) }
      end
    end
  end

  describe 'the order timeline', events: true do
    it 'records the purchase’s confirmation on each of its orders' do
      group.orders.each { |order| order.update_columns(completed_at: Time.current) }
      described_class.confirm_email(group).deliver_now

      expect(group.orders.map { |order| order.activities.where(category: 'emails').pluck(:kind) }).
        to all(eq(['order.confirmation_sent']))
    end
  end
end
