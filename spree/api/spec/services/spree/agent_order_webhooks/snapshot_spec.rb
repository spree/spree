# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::AgentOrderWebhooks::Snapshot do
  use_record_fixtures

  subject(:snapshot) { described_class.new(order) }

  let(:order) { spree_orders(:shipped) }
  let(:cart) { spree_carts(:filled) }
  let(:handed_off_at) { nil }

  before do
    set_columns(order, cart_id: cart.id, agent_profile_url: 'https://agent.example/profile', agent_handed_off_at: handed_off_at,
                       customer_note: 'Ring twice')
  end

  # The agent columns are read-only on a saved order.
  def set_columns(record, columns)
    Spree::Order.where(id: record.id).update_all(columns)
    record.reload
  end

  # Every key anywhere in the payload.
  def keys(value)
    case value
    when Hash then value.keys + value.values.flat_map { |nested| keys(nested) }
    when Array then value.flat_map { |nested| keys(nested) }
    else []
    end
  end

  describe '#order' do
    it 'holds only the listed fields, so a field added to the order is left out' do
      allow(order).to receive(:event_payload_for).and_wrap_original do |original, *args, **params|
        payload = original.call(*args, **params)
        payload['brand_new_field'] = 'secret'
        payload['items'].first['brand_new_field'] = 'secret'
        payload['fulfillments'].first['brand_new_field'] = 'secret'
        payload['fulfillments'].first['items'].first['brand_new_field'] = 'secret'
        payload
      end

      expect(snapshot.order.keys).to match_array(
        %w[number currency item_total discount_total delivery_total additional_tax_total fee_total total fulfillment_status
           items fulfillments manual_discounts]
      )
      expect(snapshot.order['items'].first.keys).to match_array(
        %w[id variant_id name options_text quantity price total thumbnail_url]
      )
      expect(snapshot.order['fulfillments'].first.keys).to match_array(
        %w[id status fulfillment_type tracking tracking_url fulfilled_at delivered_at items]
      )
      expect(keys(snapshot.order)).not_to include('brand_new_field')
    end

    it 'holds amounts as decimal strings' do
      expect(snapshot.order).to include('total' => '110.00', 'delivery_total' => '100.00', 'currency' => 'USD')
    end

    it 'holds no amounts when the channel hides prices from guests' do
      order.discounts.create!(line_item: order.line_items.first, label: 'Goodwill', amount: -1, kind: 'manual', value: 1, value_type: 'flat')
      allow(order.channel).to receive(:storefront_prices_hidden?).and_return(true)

      sent = snapshot.order

      amounts = sent.values_at('item_total', 'discount_total', 'delivery_total', 'additional_tax_total', 'fee_total', 'total')
      expect(amounts + sent['items'].flat_map { |item| item.values_at('price', 'total') }).to all(be_nil)
      expect(sent['manual_discounts']).to eq([{ 'amount' => nil }])
      expect(sent['items'].first).to include('name', 'quantity')
    end

    it "names products in the order's language, whatever language the change was made in" do
      name = order.line_items.first.name
      expect(name).to be_present

      sent = I18n.with_locale(:de) { snapshot.order }

      expect(sent['items'].first['name']).to eq(name)
      expect(sent).to eq(described_class.new(order).order)
    end

    context 'after a handoff' do
      let(:handed_off_at) { Time.current }

      it "names neither the buyer, where the order goes, its number nor the cart's token" do
        address = order.ship_address

        expect(address).to be_present
        expect([order.email, order.token, order.number, address.address1, address.lastname]).to all(be_present)
        body = snapshot.order.to_json
        [order.email, order.token, order.number, order.customer_note, address.address1, address.lastname, address.phone].compact.each do |detail|
          expect(body).not_to include(detail)
        end
        expect(snapshot.order).to include('fulfillment_status', 'items', 'total', 'fulfillments')
      end
    end
  end

  describe '#id' do
    it "is the agent's own checkout id for an order it finished" do
      expect(snapshot.id).to eq("#{cart.prefixed_id}.#{order.token}")
    end

    context 'after a handoff' do
      let(:handed_off_at) { Time.current }

      it "is the cart's prefixed id alone" do
        expect(snapshot.id).to eq(cart.prefixed_id)
      end
    end
  end

  describe '#reportable?' do
    it 'needs an agent profile, and never reads one from metadata' do
      expect(snapshot).to be_reportable

      set_columns(order, agent_profile_url: nil, agent_user_agent: 'ExampleAgent/1.0',
                         metadata: { 'agent_profile_url' => 'https://attacker.example/profile' })

      expect(described_class.new(order)).not_to be_reportable
    end

    it 'needs a placed order' do
      set_columns(order, completed_at: nil)

      expect(described_class.new(order)).not_to be_reportable
    end
  end

  context 'with a purchase divided between sellers' do
    subject(:snapshot) { described_class.new(group) }

    let(:sibling) { spree_orders(:placed) }
    let(:group) do
      Spree::OrderGroup.create!(store: order.store, cart: cart, number: 'R900100', currency: 'USD', email: 'buyer@example.com', token: 'group_token')
    end

    before do
      set_columns(order, order_group_id: group.id, cart_id: nil)
      set_columns(sibling, order_group_id: group.id, agent_profile_url: order.agent_profile_url)
    end

    it 'is one purchase, with every order inside it' do
      expect(snapshot.id).to eq("#{cart.prefixed_id}.group_token")
      expect(snapshot.order).to include('number' => 'R900100', 'total' => '220.00')
      expect(snapshot.order['orders'].size).to eq(2)
      expect(snapshot.order['orders'].flat_map(&:keys).uniq).not_to include('number', 'email')
    end

    it 'holds no amounts when the channel hides prices from guests' do
      order.channel.update!(preferred_storefront_access: 'prices_hidden')

      expect(snapshot.order['total']).to be_nil
      expect(snapshot.order['orders'].pluck('total')).to all(be_nil)
    end

    it 'is not reported until every order is placed' do
      expect(snapshot).to be_reportable

      set_columns(sibling, completed_at: nil)

      expect(described_class.new(group.reload)).not_to be_reportable
    end

    it 'treats a handoff of any order as a handoff of the purchase' do
      set_columns(sibling, agent_handed_off_at: Time.current)

      expect(snapshot.id).to eq(cart.prefixed_id)
      expect(snapshot.order).not_to have_key('number')
    end
  end
end
