require 'spec_helper'

module Spree
  RSpec.describe Orders::CreateFromCart do
    let(:store) { @default_store }
    let(:customer) { create(:user) }
    let(:cart) do
      create(:cart_with_line_items, store: store, customer: customer, line_items_count: 2).tap do |cart|
        cart.update!(
          email: customer.email,
          customer_note: 'please quote for 10k units',
          metadata: { 'campaign' => 'trade-fair' }
        )
      end
    end

    it 'is registered as a dependency' do
      expect(Spree.order_create_from_cart_service).to eq(described_class)
    end

    describe '#call' do
      it 'copies the cart into a fresh draft order and leaves the cart untouched' do
        line_item = cart.line_items.first
        line_item.update_columns(price: 7.2, price_source: 'contract')

        result = described_class.call(cart: cart)

        expect(result).to be_success
        order = result.value

        expect(order).to be_a(Spree::Order)
        expect(order.status).to eq('draft')
        # NOT the completion copy: the one-shot cart_id slot stays free.
        expect(order.cart_id).to be_nil
        expect(order.token).to be_present
        expect(order.token).not_to eq(cart.token)

        expect(order.customer).to eq(customer)
        expect(order.email).to eq(customer.email)
        expect(order.currency).to eq(cart.currency)
        expect(order.customer_note).to eq('please quote for 10k units')
        expect(order.metadata['campaign']).to eq('trade-fair')

        # Line items come over with prices and provenance as they stand.
        expect(order.line_items.count).to eq(2)
        copied = order.line_items.find_by(variant_id: line_item.variant_id)
        expect(copied.price).to eq(7.2)
        expect(copied.price_source).to eq('contract')
        expect(copied.quantity).to eq(line_item.quantity)

        # No money records: the draft's own lifecycle rebuilds them.
        expect(order.payments).to be_empty

        # The cart is untouched — the buyer keeps shopping.
        expect(cart.reload.line_items.count).to eq(2)
        expect(cart.completed_at).to be_nil
        expect(line_item.reload.price).to eq(7.2)
      end

      it 'keeps the cost each cart line was added at' do
        uncosted = cart.line_items.first
        uncosted.update_columns(cost_price: nil)
        costed = cart.line_items.second
        costed.update_columns(cost_price: 4.5)
        [uncosted, costed].each { |line_item| line_item.variant.update!(cost_price: 30, cost_currency: cart.currency) }

        order = described_class.call(cart: cart).value

        expect(order.line_items.find_by(variant_id: uncosted.variant_id).cost_price).to be_nil
        expect(order.line_items.find_by(variant_id: costed.variant_id).cost_price).to eq(4.5)
        expect(order.line_items).to all(be_cost_captured)
      end

      it 'duplicates addresses instead of sharing rows' do
        create(:delivery_method) if Spree::DeliveryMethod.none?
        country = Spree::Country.by_iso('US')
        cart.update!(
          ship_address: create(:address, country: country, state: country.states.first),
          bill_address: create(:address, country: country, state: country.states.first)
        )

        order = described_class.call(cart: cart).value

        expect(order.ship_address_id).not_to eq(cart.ship_address_id)
        expect(order.ship_address.address1).to eq(cart.ship_address.address1)
        expect(order.bill_address_id).not_to eq(cart.bill_address_id)
      end

      it 'carries what the shopper filled in at checkout' do
        definition = create(:custom_field_definition, :for_order, store: cart.store, key: 'gift_message', storefront_writable: true)
        cart.set_custom_field(definition, 'Happy birthday')

        order = described_class.call(cart: cart).value

        expect(order.custom_fields.sole.value).to eq('Happy birthday')
        expect(cart.custom_fields.count).to eq(1)
      end

      it 'carries what the shopper wrote on each line' do
        definition = create(:custom_field_definition, :for_line_item, store: cart.store, namespace: 'custom')
        cart.line_items.first.set_custom_field(definition, 'Anna')

        order = described_class.call(cart: cart).value

        expect(order.line_items.first.get_custom_field('custom.engraving').value).to eq('Anna')
      end

      it 'stamps created_by and honors a customer override' do
        admin = create(:admin_user)
        other_customer = create(:user)

        order = described_class.call(cart: cart, created_by: admin, customer: other_customer).value

        expect(order.created_by).to eq(admin)
        expect(order.customer).to eq(other_customer)
        expect(order.email).to eq(other_customer.email)
      end

      it "carries the buyer's purchase order number and document" do
        cart.update!(po_number: 'PO-4471')
        cart.po_document.attach(io: StringIO.new('%PDF-1.4 purchase order'), filename: 'po.pdf', content_type: 'application/pdf')

        order = described_class.call(cart: cart).value

        expect(order.po_number).to eq('PO-4471')
        expect(order.po_document).to be_attached
        expect(order.po_document.blob_id).to eq(cart.reload.po_document.blob_id)
        expect(cart.po_document).to be_attached
      end

      it 'fails rather than silently dropping a document the order refuses' do
        cart.po_document.attach(io: StringIO.new('%PDF-1.4 purchase order'), filename: 'po.pdf', content_type: 'application/pdf')
        allow_any_instance_of(ActiveStorage::Attached::One).to receive(:attach).and_return(nil)

        result = nil
        expect { result = described_class.call(cart: cart) }.not_to change(Spree::Order, :count)

        expect(result).to be_failure
        expect(result.error.to_s).to be_present
      end

      # Without a node the draft would resolve to the buyer's remaining
      # membership and tax the sale as a business the cart was not for.
      it 'refuses a cart naming a company its buyer has left' do
        company = create(:company, store: store)
        membership = create(:company_membership, company: company, customer: customer)
        cart.update!(company: company)
        membership.destroy!

        result = nil
        expect { result = described_class.call(cart: cart.reload) }.not_to change(Spree::Order, :count)

        expect(result).to be_failure
      end

      it 'fails without a cart' do
        result = described_class.call(cart: nil)

        expect(result).to be_failure
        expect(result.value).to eq(:cart_is_required)
      end
    end

    describe 'cart copiers' do
      let(:received) { [] }
      let(:copier) { ->(**args) { received << args } }

      before { allow(Spree).to receive(:cart_copiers).and_return([copier]) }

      # Extensions keep their own records against cart lines; the map is how
      # they find each line's copy on the draft.
      it 'hands each copier the cart, the draft and every cart line paired with its copy' do
        order = described_class.call(cart: cart).value

        expect(received.size).to eq(1)
        expect(received.first[:cart]).to eq(cart)
        expect(received.first[:order]).to eq(order)

        line_item_map = received.first[:line_item_map]
        expect(line_item_map.keys).to match_array(cart.line_items.to_a)
        line_item_map.each do |cart_line_item, order_line_item|
          expect(order_line_item.order_id).to eq(order.id)
          expect(order_line_item.variant_id).to eq(cart_line_item.variant_id)
        end
      end

      it 'leaves no draft behind when a copier raises' do
        allow(Spree).to receive(:cart_copiers).and_return([->(**) { raise ActiveRecord::RecordInvalid, Spree::Order.new }])

        expect { described_class.call(cart: cart) }.not_to change(Spree::Order, :count)
      end
    end
  end
end
