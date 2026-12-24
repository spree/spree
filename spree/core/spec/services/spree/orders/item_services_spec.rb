require 'spec_helper'

RSpec.describe 'draft order item services' do
  use_record_fixtures

  let(:order) { spree_orders(:empty) }
  let(:variant) { spree_variants(:large_mug) }

  it 'registers order-side twins of the cart item services' do
    expect(Spree.order_add_item_service).to eq(Spree::Orders::AddItem)
    expect(Spree.order_update_item_service).to eq(Spree::Orders::UpdateItem)
    expect(Spree.order_remove_line_item_service).to eq(Spree::Orders::RemoveLineItem)
  end

  it 'updates quantity with recalculation and metadata without' do
    Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1)
    line_item = order.line_items.sole

    result = Spree::Orders::UpdateItem.call(order: order, line_item: line_item, quantity: 3, metadata: { 'note' => 'gift' })

    expect(result).to be_success
    expect(line_item.reload.quantity).to eq(3)
    expect(line_item.metadata['note']).to eq('gift')
    # Recalculation persisted the order-level counters.
    expect(order.reload.total_quantity).to eq(3)

    expect(Spree::Orders::UpdateItem.call(order: order, line_item: line_item, metadata: { 'note' => 'updated' })).to be_success
    expect(line_item.reload.metadata['note']).to eq('updated')
    expect(line_item.quantity).to eq(3)
  end

  it "corrects a line's custom fields with staff rules, and reports a refused value on the line" do
    Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1)
    line_item = order.line_items.sole
    engraving = create_custom_field_definition(
      resource_type: 'Spree::LineItem',
      key: 'engraving',
      label: 'Engraving',
      storefront_writable: true,
      store: order.store,
      validations: { required: true, max: 5 }
    )
    staff_note = create_custom_field_definition(
      label: 'Custom Field',
      store: order.store,
      resource_type: 'Spree::LineItem',
      key: 'packing_note'
    )

    result = Spree::Orders::UpdateItem.call(order: order, line_item: line_item, custom_fields: [
      { custom_field_definition_id: engraving.prefixed_id, value: 'Anna' },
      { custom_field_definition_id: staff_note.prefixed_id, value: 'Gift box' }
    ])
    expect(result).to be_success
    expect(line_item.reload.custom_fields.map(&:value)).to contain_exactly('Anna', 'Gift box')

    blanked = Spree::Orders::UpdateItem.call(
      order: order, line_item: line_item, custom_fields: [{ custom_field_definition_id: engraving.prefixed_id, value: '' }]
    )
    expect(blanked).to be_success

    refused = Spree::Orders::UpdateItem.call(
      order: order, line_item: line_item, custom_fields: [{ custom_field_definition_id: engraving.prefixed_id, value: 'Annabelle' }]
    )
    expect(refused).to be_failure
    expect(line_item.errors.attribute_names).to include(:'custom_fields[0].value')
  end

  it 'takes custom fields back when the rest of the update is refused' do
    Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1)
    line_item = order.line_items.sole
    engraving = create_custom_field_definition(
      resource_type: 'Spree::LineItem',
      key: 'engraving',
      label: 'Engraving',
      storefront_writable: true,
      store: order.store
    )
    # The fields are written as they are assigned; the save then fails.
    allow(line_item).to(receive(:update).and_wrap_original { |original, attributes| original.call(attributes) && false })

    result = ActiveRecord::Base.transaction do
      Spree::Orders::UpdateItem.call(order: order, line_item: line_item,
                                     custom_fields: [{ custom_field_definition_id: engraving.prefixed_id, value: 'Ben' }])
    end

    expect(result).to be_failure
    expect(Spree::CustomField.where(resource: line_item)).to be_empty
  end

  it 'adds items to a draft order' do
    result = Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 2)

    expect(result).to be_success
    expect(order.line_items.sole.quantity).to eq(2)
  end

  it 'keeps a gift card through a quantity change and resizes it to the new total' do
    Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true)
    Spree::Orders::AddItem.call(order: order, variant: spree_variants(:large_mug).tap do |variant|
      variant.update!(prices: [{ currency: 'USD', amount: 20 }])
    end, quantity: 3)
    gift_card = Spree::GiftCard.create!(amount: 100, store: order.store)
    order.apply_gift_card(gift_card)
    expect(order.reload.gift_card_total).to eq(60)

    expect(Spree::Orders::UpdateItem.call(order: order, line_item: order.line_items.sole, quantity: 1)).to be_success

    expect(order.reload.gift_card).to eq(gift_card)
    expect(order.gift_card_total).to eq(20)
    expect(gift_card.reload.amount_used).to eq(20)
  end

  # A line's unit price can depend on how many of it are being bought, so a
  # quantity edit on a draft is a pricing question and not only an arithmetic
  # one (docs/plans/6.0-volume-pricing.md).
  describe 'quantity breaks' do
    let(:price_list) { Spree::PriceList.create!(name: 'Price List 1', status: 'active', store: @default_store) }

    before do
      variant.prices.base_prices.with_currency(order.currency).update_all(amount: 20.00)
      Spree::Price.create!(variant: variant, currency: order.currency, amount: 10.00, price_list: price_list, min_quantity: 1)
      Spree::Price.create!(variant: variant, currency: order.currency, amount: 8.00, price_list: price_list, min_quantity: 24)
    end

    it 'charges the deeper rung once the line reaches it' do
      Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1)
      line_item = order.line_items.sole
      expect(line_item.price).to eq(10.00)

      Spree::Orders::UpdateItem.call(order: order, line_item: line_item, quantity: 24)

      expect(line_item.reload.price).to eq(8.00)
      expect(order.reload.item_total).to eq(192.00)
    end

    it 'returns to the shallower rung when the line shrinks back below it' do
      Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 24)
      line_item = order.line_items.sole
      expect(line_item.price).to eq(8.00)

      Spree::Orders::UpdateItem.call(order: order, line_item: line_item, quantity: 2)

      expect(line_item.reload.price).to eq(10.00)
    end

    # Someone agreed that figure for this order; no quantity may overwrite it.
    it 'leaves a negotiated line at its agreed price' do
      Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1, price: '7.20')
      line_item = order.line_items.sole

      Spree::Orders::UpdateItem.call(order: order, line_item: line_item, quantity: 24)

      expect(line_item.reload.price).to eq(7.20)
      expect(line_item.price_source).to eq('manual')
    end
  end

  describe 'negotiated (manual) prices' do
    it 'adds an item at a negotiated price, stamped manual' do
      result = Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 10, price: '7.20')

      expect(result).to be_success
      line_item = order.line_items.sole
      expect(line_item.price).to eq(7.2)
      expect(line_item.price_source).to eq('manual')
      expect(line_item.price_list_id).to be_nil
    end

    it 'sets a negotiated price on an existing line and keeps it through quantity changes' do
      Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1)
      line_item = order.line_items.sole

      result = Spree::Orders::UpdateItem.call(order: order, line_item: line_item, price: '7.20')

      expect(result).to be_success
      expect(line_item.reload.price).to eq(7.2)
      expect(line_item.price_source).to eq('manual')
      # Order totals follow the negotiated price.
      expect(order.reload.item_total).to eq(7.2)

      Spree::Orders::UpdateItem.call(order: order, line_item: line_item, quantity: 4)

      expect(line_item.reload.price).to eq(7.2)
      expect(order.reload.item_total).to eq(28.8)
    end

    it 'reverts to catalog pricing on an explicit nil price' do
      Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1, price: '7.20')
      line_item = order.line_items.sole
      catalog_price = variant.price_in(order.currency).amount

      result = Spree::Orders::UpdateItem.call(order: order, line_item: line_item, price: nil)

      expect(result).to be_success
      expect(line_item.reload.price).to eq(catalog_price)
      expect(line_item.price_source).to be_nil
    end

    # BigDecimal parses 'NaN' and 'Infinity' and neither is negative, so
    # without a finite? check they reach the insert and fail as a 500.
    ['12,50', 'NaN', 'Infinity', '-1'].each do |bad_price|
      it "refuses a price of #{bad_price} rather than coercing it, and says why" do
        Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1)
        line_item = order.line_items.sole

        result = Spree::Orders::UpdateItem.call(order: order, line_item: line_item, price: bad_price)

        expect(result).to be_failure
        expect(result.error.to_s).to be_present
        expect(line_item.reload.price_source).to be_nil
      end

      it "refuses adding an item priced #{bad_price}" do
        result = Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1, price: bad_price)

        expect(result).to be_failure
        expect(result.error.to_s).to be_present
        expect(order.reload.line_items).to be_empty
      end
    end

    it 'refuses a price override once the order is placed, saying why' do
      Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1)
      line_item = order.line_items.sole
      order.update_columns(status: 'placed', completed_at: Time.current)

      result = Spree::Orders::UpdateItem.call(order: order, line_item: line_item, price: '7.20')

      expect(result).to be_failure
      expect(result.error.to_s).to include('placed order')
      expect(line_item.reload.price_source).to be_nil

      add_result = Spree::Orders::AddItem.call(order: order, variant: spree_variants(:large_hoodie), quantity: 1, price: '7.20')
      expect(add_result).to be_failure
      expect(add_result.error.to_s).to include('placed order')
    end
  end

  describe 'on an order that has been paid in full' do
    before do
      Spree::Orders::AddItem.call(order: order, variant: variant, quantity: 1)
      order.update_columns(status: 'placed', completed_at: Time.current)
      create_payment(response_code: 'BGS-1', amount: order.reload.total, order: order, status: 'completed')
      order.update_statuses!
    end

    it 'measures what has been paid against the total a quantity change leaves' do
      line_item = order.line_items.sole

      expect do
        Spree::Orders::UpdateItem.call(order: order, line_item: line_item, quantity: 2)
      end.to change { order.reload.payment_status }.from('paid').to('partially_paid')
    end
  end

  # A placed order is re-summed from its recorded tax rows, so a quantity edit
  # through the line-item endpoint must move the line's tax with it.
  describe 'changing the quantity of a taxed line on a placed order' do
    let(:order) { create(:completed_order_with_totals, store: @default_store) }
    let(:line_item) { order.line_items.first }

    before do
      line_item.update_columns(price: '44.99'.to_d, quantity: 2)
      create(:tax_rate, store: order.store, country_code: order.tax_country.iso, amount: '0.1'.to_d, tax_category: line_item.tax_category)
      order.tax_provider.estimate(order, **order.tax_estimate_inputs)
      order.recalculate_totals!
    end

    it 'scales the line tax and the order total' do
      previous_total = order.reload.total

      expect(Spree::Orders::UpdateItem.call(order: order, line_item: line_item.reload, quantity: 1)).to be_success

      expect(line_item.reload.additional_tax_total).to eq('4.50'.to_d)
      expect(previous_total - order.reload.total).to eq('49.49'.to_d)
    end

    it 'scales from the quantity a concurrent edit left' do
      stale_line_item = line_item.reload
      Spree::LineItem.find(line_item.id).update!(quantity: 3)

      expect(Spree::Orders::UpdateItem.call(order: order, line_item: stale_line_item, quantity: 4)).to be_success

      expect(line_item.reload.additional_tax_total).to eq('18.0'.to_d)
    end

    # Nothing to scale from, so the line is taxed afresh.
    it 'taxes a line that held no units' do
      line_item.update_columns(quantity: 0)

      expect(Spree::Orders::UpdateItem.call(order: order, line_item: line_item.reload, quantity: 1)).to be_success

      expect(line_item.reload.additional_tax_total).to eq('4.50'.to_d)
      expect(line_item.tax_lines.sum(:amount)).to eq('4.50'.to_d)
    end
  end
end
