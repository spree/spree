require 'spec_helper'

module Spree
  RSpec.describe Carts::UpsertItems do
    use_record_fixtures

    let(:store) { spree_stores(:other) }
    let(:user) { create_customer(email: 'customer1@example.com', store: store) }
    let(:cart) { Spree::Cart.create!(currency: 'USD', customer: user, store: store) }
    let!(:stock_location) { Spree::StockLocation.create!(name: 'Depot', store: store) }
    let(:variant) { create_variant(sku: 'SKU-1', product: spree_products(:elsewhere)) }
    let(:variant2) { create_variant(sku: 'SKU-2', product: spree_products(:other_elsewhere)) }

    before do
      [variant, variant2].each do |v|
        stock_location.stock_level_or_create(v).update!(count_on_hand: 10)
        store.products << v.product unless store.products.include?(v.product)
      end
    end

    describe '#call' do
      subject { described_class.call(cart: cart, items: items) }

      context 'with empty items' do
        let(:items) { [] }

        it 'returns success without changes' do
          expect(subject).to be_success
        end
      end

      context 'creating new line items' do
        let(:items) do
          [
            { variant_id: variant.prefixed_id, quantity: 2 },
            { variant_id: variant2.prefixed_id, quantity: 3 }
          ]
        end

        it 'estimates the whole cart once, not each new line' do
          tax_category = Spree::TaxCategory.create!(name: 'Taxable', store: store)
          Spree::TaxRate.create!(name: 'US', amount: 0.1, tax_category: tax_category, country_code: 'US', store: store)
          [variant, variant2].each { |v| v.product.update!(tax_category: tax_category) }
          estimates = []
          allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:estimate).and_wrap_original do |original, owner, items = nil, **inputs|
            estimates << items
            original.call(owner, items, **inputs)
          end

          expect(subject).to be_success
          # A nil item list is a full estimate. A line quote passes that line.
          expect(estimates).to eq([nil])
          expect(cart.reload.line_items.map(&:additional_tax_total)).to all(be_positive)
        end

        it 'creates line items with correct quantities' do
          expect(subject).to be_success
          cart.reload
          expect(cart.items.find_by(variant: variant).quantity).to eq(2)
          expect(cart.items.find_by(variant: variant2).quantity).to eq(3)
        end
      end

      context 'upserting existing line items' do
        let!(:existing_line_item) { Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 5) }

        let(:items) do
          [{ variant_id: variant.prefixed_id, quantity: 2 }]
        end

        it 'sets quantity instead of incrementing' do
          expect(subject).to be_success
          expect(existing_line_item.reload.quantity).to eq(2)
        end
      end

      context 'mix of new and existing line items' do
        let!(:existing_line_item) { Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 5) }

        let(:items) do
          [
            { variant_id: variant.prefixed_id, quantity: 1 },
            { variant_id: variant2.prefixed_id, quantity: 4 }
          ]
        end

        it 'updates existing and creates new' do
          expect(subject).to be_success
          cart.reload
          expect(existing_line_item.reload.quantity).to eq(1)
          expect(cart.items.find_by(variant: variant2).quantity).to eq(4)
        end
      end

      context 'with default quantity' do
        let(:items) { [{ variant_id: variant.prefixed_id }] }

        it 'defaults quantity to 1' do
          expect(subject).to be_success
          expect(cart.items.find_by(variant: variant).quantity).to eq(1)
        end
      end

      context 'with metadata' do
        let(:items) do
          [{ variant_id: variant.prefixed_id, quantity: 1, metadata: { 'gift' => true } }]
        end

        it 'sets metadata on new line item' do
          expect(subject).to be_success
          expect(cart.items.find_by(variant: variant).metadata).to include('gift' => true)
        end

        context 'merging metadata on existing line item' do
          let!(:existing_line_item) do
            Spree::LineItem.create!(
              price: 10,
              cart: cart,
              order: nil,
              variant: variant,
              quantity: 1,
              metadata: { 'existing' => 'val' }
            )
          end

          let(:items) do
            [{ variant_id: variant.prefixed_id, quantity: 2, metadata: { 'new_key' => 'new_val' } }]
          end

          it 'merges metadata' do
            expect(subject).to be_success
            expect(existing_line_item.reload.metadata).to include('existing' => 'val', 'new_key' => 'new_val')
          end
        end
      end

      context 'with invalid variant_id' do
        let(:items) do
          [{ variant_id: 'variant_invalid999', quantity: 1 }]
        end

        it 'raises RecordNotFound with variant details' do
          expect { subject }.to raise_error(ActiveRecord::RecordNotFound) do |error|
            expect(error.model).to eq('Spree::Variant')
            expect(error.message).to include('variant_invalid999')
          end
        end
      end

      context 'with nil items' do
        let(:items) { nil }

        it 'returns success without changes' do
          expect(subject).to be_success
        end
      end

      context 'with blank variant_id in entry' do
        let(:items) { [{ variant_id: '', quantity: 1 }] }

        it 'skips the entry and returns success' do
          expect(subject).to be_success
          expect(cart.items.count).to eq(0)
        end
      end

      context 'with nil variant_id in entry' do
        let(:items) { [{ variant_id: nil, quantity: 1 }] }

        it 'skips the entry and returns success' do
          expect(subject).to be_success
          expect(cart.items.count).to eq(0)
        end
      end

      context 'with variant not available in cart currency' do
        let(:cart) { Spree::Cart.create!(customer: user, store: store, currency: 'GBP') }
        let(:items) { [{ variant_id: variant.prefixed_id, quantity: 1 }] }

        # Partial success: one unpriceable line must not cost the customer the
        # rest of the batch, so it comes back as a warning instead.
        it 'skips the item and reports it as a warning' do
          workflow = described_class.new
          result = workflow.call(cart: cart, items: items)

          expect(result).to be_success
          expect(cart.items.count).to eq(0)
          expect(workflow.warnings.first.code).to eq('currency_unavailable')
          expect(workflow.warnings.first.message).to include('is not available in GBP')
        end
      end

      context 'with variant from another store' do
        let(:other_variant) { spree_variants(:shirt) }

        before do
          other_variant.stock_levels.first.update!(count_on_hand: 10)
        end

        let(:items) { [{ variant_id: other_variant.prefixed_id, quantity: 1 }] }

        it 'raises RecordNotFound with variant details' do
          expect { subject }.to raise_error(ActiveRecord::RecordNotFound) do |error|
            expect(error.model).to eq('Spree::Variant')
            expect(error.message).to include(other_variant.prefixed_id)
          end
        end
      end

      context 'with string keys in params' do
        let(:items) do
          [{ 'variant_id' => variant.prefixed_id, 'quantity' => 3 }]
        end

        it 'handles string keys' do
          expect(subject).to be_success
          expect(cart.items.find_by(variant: variant).quantity).to eq(3)
        end
      end

      context 'with duplicate variant in items array' do
        let(:items) do
          [
            { variant_id: variant.prefixed_id, quantity: 2 },
            { variant_id: variant.prefixed_id, quantity: 5 }
          ]
        end

        it 'last entry wins' do
          expect(subject).to be_success
          expect(cart.items.where(variant: variant).count).to eq(1)
          expect(cart.items.find_by(variant: variant).quantity).to eq(5)
        end
      end

      context 'sets correct price from variant' do
        let(:items) { [{ variant_id: variant.prefixed_id, quantity: 1 }] }

        it 'line item price matches variant price' do
          expect(subject).to be_success
          line_item = cart.items.find_by(variant: variant)
          expect(line_item.price).to eq(variant.amount_in(cart.currency))
        end
      end

      context 'recalculates cart totals' do
        let(:items) do
          [
            { variant_id: variant.prefixed_id, quantity: 2 },
            { variant_id: variant2.prefixed_id, quantity: 1 }
          ]
        end

        it 'updates cart item_total' do
          expect(subject).to be_success
          cart.reload
          expected_total = (variant.amount_in(cart.currency) * 2) + variant2.amount_in(cart.currency)
          expect(cart.item_total).to eq(expected_total)
        end
      end

      context 'rolls back on failure mid-batch' do
        let(:items) do
          [
            { variant_id: variant.prefixed_id, quantity: 1 },
            { variant_id: 'variant_doesnotexist', quantity: 1 }
          ]
        end

        it 'does not persist partial changes' do
          expect { subject }.to raise_error(ActiveRecord::RecordNotFound)
          expect(cart.reload.items.find_by(variant: variant)).to be_nil
        end
      end

      context 'does not touch unrelated existing line items' do
        let!(:unrelated_line_item) { Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 3) }

        let(:items) do
          [{ variant_id: variant2.prefixed_id, quantity: 1 }]
        end

        it 'leaves unrelated line items unchanged' do
          expect(subject).to be_success
          expect(unrelated_line_item.reload.quantity).to eq(3)
        end
      end
    end

    describe 'the validate hook' do
      after { Spree.hooks.clear! }

      let(:items) do
        [
          { variant_id: variant.prefixed_id, quantity: 1 },
          { variant_id: variant2.prefixed_id, quantity: 99 }
        ]
      end

      it 'skips a rejected item and applies the rest' do
        Spree.hooks.register('carts.upsert_items.validate') do |flow|
          next if flow.quantity <= 10

          flow.errors.add(:quantity, :purchase_limit_exceeded, message: 'at most 10 per item')
          flow.reject!
        end

        workflow = described_class.new
        result = workflow.call(cart: cart, items: items)

        expect(result).to be_success
        expect(cart.items.map(&:variant)).to eq([variant])

        warning = workflow.warnings.sole
        expect(warning.item_index).to eq(1)
        expect(warning.variant).to eq(variant2)
        expect(warning.code).to eq('purchase_limit_exceeded')
        expect(warning.message).to eq('Quantity at most 10 per item')
      end

      # Each item is judged on its own — a rejection must not leak errors
      # into the next item's dispatch.
      it 'validates every item independently' do
        seen = []
        Spree.hooks.register('carts.upsert_items.validate') do |flow|
          seen << [flow.variant, flow.quantity]
          flow.reject!('nope') if flow.quantity == 99
        end

        described_class.call(cart: cart, items: items)

        expect(seen).to eq([[variant, 1], [variant2, 99]])
      end

      it 'exposes the whole batch for cross-item rules' do
        batch_size = nil
        Spree.hooks.register('carts.upsert_items.validate') { |flow| batch_size = flow.items.size }

        described_class.call(cart: cart, items: items)

        expect(batch_size).to eq(2)
      end
    end

    # A line that cannot be saved is that line's problem. Failing the batch
    # would throw away every other item the customer still wants.
    describe 'a line item that will not save' do
      let(:items) do
        [
          { variant_id: variant.prefixed_id, quantity: 1 },
          { variant_id: variant2.prefixed_id, quantity: 999 }
        ]
      end

      before { variant2.stock_levels.first.update!(count_on_hand: 1, backorderable: false) }

      it 'warns and keeps the rest of the batch' do
        workflow = described_class.new
        result = workflow.call(cart: cart, items: items)

        expect(result).to be_success
        expect(cart.reload.items.map(&:variant)).to eq([variant])
        expect(workflow.warnings.sole.item_index).to eq(1)
      end
    end

    describe 'removals' do
      let!(:line_item) { Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 2) }

      it 'removes the line item when quantity is zero' do
        result = described_class.call(cart: cart, items: [{ variant_id: variant.prefixed_id, quantity: 0 }])

        expect(result).to be_success
        expect(cart.reload.items).to be_empty
      end

      it 'applies edits and removals in one pass' do
        result = described_class.call(cart: cart, items: [
          { variant_id: variant.prefixed_id, quantity: 0 },
          { variant_id: variant2.prefixed_id, quantity: 3 }
        ])

        expect(result).to be_success
        expect(cart.reload.items.map(&:variant)).to eq([variant2])
        expect(cart.items.sole.quantity).to eq(3)
      end
    end

    describe 'fields customers fill in' do
      let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1', store: store) }
      let!(:engraving) do
        create_custom_field_definition(
          resource_type: 'Spree::LineItem',
          key: 'engraving',
          label: 'Engraving',
          storefront_writable: true,
          store: store
        )
      end
      let(:engraved) { [{ key: 'custom.engraving', value: 'Anna' }] }

      before do
        product_type.product_type_custom_field_definitions.create!(custom_field_definition: engraving)
        variant.product.update!(product_type: product_type)
      end

      it "sets the quantity of the variant's line holding the same values, and adds a line for others" do
        line = Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: variant)
        line.set_custom_field(engraving, 'Anna')

        result = described_class.call(cart: cart, items: [
          { variant_id: variant.prefixed_id, quantity: 3, custom_fields: engraved },
          { variant_id: variant.prefixed_id, quantity: 1, custom_fields: [{ key: 'custom.engraving', value: 'Ben' }] }
        ])

        expect(result).to be_success
        expect(line.reload.quantity).to eq(3)
        expect(cart.reload.line_items.count).to eq(2)
      end

      it 'changes the values of the line an entry names in place' do
        line = Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: variant)
        Spree::LineItem.create!(
          quantity: 1,
          price: 10,
          cart: cart,
          order: nil,
          variant: variant
        ).set_custom_field(engraving, 'Anna')

        result = described_class.call(cart: cart, items: [{ line_item_id: line.id, quantity: 2, custom_fields: engraved }])

        expect(result).to be_success
        expect(line.reload.quantity).to eq(2)
        expect(line.get_custom_field('custom.engraving').value).to eq('Anna')
        expect(cart.reload.line_items.count).to eq(2)
      end

      it 'refuses the batch over a field the product does not take, keyed to the entry' do
        result = described_class.call(cart: cart, items: [
          { variant_id: variant2.prefixed_id, quantity: 1 },
          { variant_id: variant2.prefixed_id, quantity: 1, custom_fields: engraved }
        ])

        expect(result).to be_failure
        expect(result.error.value.details[:'items[1].custom_fields.custom.engraving']).to include(a_hash_including(error: :not_taken_by_product))
      end

      it "counts the variant's other lines towards its quantity rules" do
        Spree::LineItem.create!(
          price: 10,
          cart: cart,
          order: nil,
          variant: variant,
          quantity: 2
        ).set_custom_field(engraving, 'Anna')
        allow(cart).to receive(:quantity_rule_violation).and_call_original

        described_class.call(cart: cart, items: [{ variant_id: variant.prefixed_id, quantity: 3 }])

        expect(cart).to have_received(:quantity_rule_violation).with(variant, 5)
      end

      it 'removes every line of a variant when an entry names only the variant' do
        Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: variant)
        Spree::LineItem.create!(
          quantity: 1,
          price: 10,
          cart: cart,
          order: nil,
          variant: variant
        ).set_custom_field(engraving, 'Anna')

        expect(described_class.call(cart: cart, items: [{ variant_id: variant.prefixed_id, quantity: 0 }])).to be_success
        expect(cart.reload.line_items).to be_empty
      end

      it "counts every entry of the batch towards a variant's quantity rules" do
        allow(cart).to receive(:quantity_rule_violation).and_call_original

        described_class.call(cart: cart, items: [
          { variant_id: variant.prefixed_id, quantity: 2, custom_fields: engraved },
          { variant_id: variant.prefixed_id, quantity: 2, custom_fields: [{ key: 'custom.engraving', value: 'Ben' }] }
        ])

        expect(cart).to have_received(:quantity_rule_violation).with(variant, 4).at_least(:once)
      end

      it 'adds a variant back after an earlier entry of the batch removed it' do
        Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: variant)

        result = described_class.call(cart: cart, items: [
          { variant_id: variant.prefixed_id, quantity: 0 },
          { variant_id: variant.prefixed_id, quantity: 2 }
        ])

        expect(result).to be_success
        expect(cart.reload.line_items.map(&:quantity)).to eq([2])
      end

      it "removes a line named twice once, and leaves the variant's other lines" do
        plain = Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: variant)
        engraved_line = Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: variant)
        engraved_line.set_custom_field(engraving, 'Anna')

        described_class.call(cart: cart, items: [{ line_item_id: plain.id, quantity: 0 }, { line_item_id: plain.id, quantity: 0 }])

        expect(cart.reload.line_items).to eq([engraved_line])
      end

      it 'asks the stock check about what a batch leaves, removals applied first' do
        allow(cart.store).to receive(:internal_inventory?).and_return(false)
        asked = nil
        stub_const('Spree::Carts::CheckAvailability', Class.new do
          define_singleton_method(:call) do |items:, **|
            asked = items
            Spree::ServiceModule::Result.new(true, [], nil)
          end
        end)

        described_class.call(cart: cart, items: [
          { variant_id: variant.prefixed_id, quantity: 5 },
          { variant_id: variant.prefixed_id, quantity: 0 }
        ])

        expect(asked).to eq([{ variant: variant, quantity: 5 }])
      end

      it 'moves units between two lines of a variant within its stock' do
        variant.stock_levels.first.update!(count_on_hand: 5)
        engraved_line = Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 4)
        engraved_line.set_custom_field(engraving, 'Anna')
        plain = Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 1)

        result = described_class.call(cart: cart, items: [{ line_item_id: plain.id, quantity: 4 }, { line_item_id: engraved_line.id, quantity: 1 }])

        expect(result).to be_success
        expect(cart.reload.warnings).to be_blank
        expect([plain.reload.quantity, engraved_line.reload.quantity]).to eq([4, 1])
      end

      it 'removes only the line an entry names' do
        plain = Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: variant)
        engraved_line = Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: variant)
        engraved_line.set_custom_field(engraving, 'Anna')

        expect(described_class.call(cart: cart, items: [{ line_item_id: engraved_line.id, quantity: 0 }])).to be_success
        expect(cart.reload.line_items).to eq([plain])
      end
    end

    # Emptying a cart the gateway already took money for left it unable to
    # complete, so the payment webhook could never place the order and the
    # buyer stayed charged without one (SANDBOX-V2-1Y).
    describe 'a cart whose contents are fixed' do
      let!(:line_item) { Spree::LineItem.create!(price: 10, cart: cart, order: nil, variant: variant, quantity: 2) }
      let(:removal) { [{ variant_id: variant.prefixed_id, quantity: 0 }] }

      shared_examples 'refusing the change' do
        it 'refuses with completion_in_progress and leaves the lines alone' do
          result = nil

          expect { result = described_class.call(cart: cart, items: removal) }.
            not_to(change { cart.reload.line_items.pluck(:id, :quantity) })

          expect(result).to be_failure
          expect(result.error.value[:code]).to eq('completion_in_progress')
          expect(result.error.value[:message]).to eq(I18n.t('spree.cart_completion_in_progress'))
        end
      end

      context 'when a payment session has settled' do
        before do
          Spree::PaymentSessions::Bogus.create!(
            payment_method: spree_payment_methods(:credit_card),
            external_id: 'bogus_1',
            external_data: { 'client_secret' => 'bogus_secret_1' },
            status: 'pending',
            currency: 'USD',
            cart: cart,
            amount: 10
          ).update_column(:status, 'completed')
        end

        include_examples 'refusing the change'

        it 'refuses a quantity change too' do
          result = described_class.call(cart: cart, items: [{ variant_id: variant.prefixed_id, quantity: 5 }])

          expect(result).to be_failure
          expect(line_item.reload.quantity).to eq(2)
        end
      end

      context 'while a completion claim is live' do
        before { cart.update_column(:completing_at, Time.current) }

        include_examples 'refusing the change'
      end

      context 'when the session settles after the first check' do
        before do
          # Stands in for the gateway's confirm settling the session while the
          # availability and pricing steps were running.
          allow_any_instance_of(described_class).to receive(:resolve_prices).and_wrap_original do |original, *args|
            Spree::PaymentSessions::Bogus.create!(
              payment_method: spree_payment_methods(:credit_card),
              external_id: "bogus_#{SecureRandom.hex(3)}",
              external_data: { 'client_secret' => "bogus_secret_#{SecureRandom.hex(3)}" },
              status: 'pending',
              currency: 'USD',
              cart: cart,
              amount: 10
            ).update_column(:status, 'completed')
            original.call(*args)
          end
        end

        include_examples 'refusing the change'
      end

      context 'when the only session is still pending' do
        before do
          Spree::PaymentSessions::Bogus.create!(
            payment_method: spree_payment_methods(:credit_card),
            external_id: 'bogus_3',
            external_data: { 'client_secret' => 'bogus_secret_3' },
            status: 'pending',
            currency: 'USD',
            cart: cart,
            amount: 10
          )
        end

        it 'applies the change' do
          result = described_class.call(cart: cart, items: removal)

          expect(result).to be_success
          expect(cart.reload.items).to be_empty
        end
      end
    end

    describe 'naming the line' do
      let(:gift_card_variant) do
        create_product(
          name: 'Gift Card',
          gift_card: true,
          prices: [{ currency: 'USD', amount: 50 }],
          store: store
        ).default_variant
      end
      let!(:for_alex) { Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: gift_card_variant) }
      let!(:for_sam) { Spree::LineItem.create!(quantity: 1, price: 10, cart: cart, order: nil, variant: gift_card_variant) }

      before do
        for_alex.assign_gift_card_recipient(email: 'alex@example.com')
        for_sam.assign_gift_card_recipient(email: 'sam@example.com')
      end

      it 'changes that line, not the first one holding the variant' do
        result = described_class.call(cart: cart, items: [{ variant_id: gift_card_variant.prefixed_id, line_item_id: for_sam.id, quantity: 3 }])

        expect(result).to be_success
        expect(for_sam.reload.quantity).to eq(3)
        expect(for_alex.reload.quantity).to eq(1)
      end

      it 'removes every recipient\'s line when only the variant is named, as a removal for a discontinued product does' do
        described_class.call(cart: cart, items: [{ variant_id: gift_card_variant.prefixed_id, quantity: 0 }])

        expect(cart.reload.line_items).to be_empty
      end

      it 'removes that line' do
        described_class.call(cart: cart, items: [{ variant_id: gift_card_variant.prefixed_id, line_item_id: for_sam.id, quantity: 0 }])

        expect(cart.reload.line_items).to contain_exactly(for_alex)
      end
    end

    # The reason this is a batch workflow rather than a loop over AddItem:
    # the money math runs once no matter how many items arrive.
    it 'recalculates the cart once for the whole batch' do
      recalculate = Spree.cart_recalculate_workflow
      expect(recalculate).to receive(:new).once.and_call_original

      described_class.call(cart: cart, items: [
        { variant_id: variant.prefixed_id, quantity: 1 },
        { variant_id: variant2.prefixed_id, quantity: 2 }
      ])
    end
    # The Reserve step re-holds the whole cart, so a line elsewhere in it that
    # has run out fails the check. Taking stock back must not be refused for
    # that, or a discontinued variant's line can never leave a cart in checkout.
    describe 'stock reservations in checkout' do
      let(:cart) { Spree::Cart.create!(currency: 'USD', email: 'buyer@example.com', customer: user, store: store) }
      let(:short_level) { stock_location.stock_level_or_create(variant2) }

      before do
        [variant, variant2].each { |v| stock_location.stock_level_or_create(v).update!(backorderable: false) }
        expect(described_class.call(cart: cart, items: [
          { variant_id: variant.prefixed_id, quantity: 3 },
          { variant_id: variant2.prefixed_id, quantity: 2 }
        ])).to be_success
        expect(cart.reload).to be_in_checkout
        short_level.stock_reservations.delete_all
        short_level.update_columns(count_on_hand: 0, reserved_count: 0)
      end

      it 'removes a line though another line has run out, and releases its holds' do
        level = stock_location.stock_level_or_create(variant)

        expect(described_class.call(cart: cart, items: [{ variant_id: variant.prefixed_id, quantity: 0 }])).to be_success
        expect(cart.reload.line_items.map(&:variant)).to eq([variant2])
        expect(Spree::StockReservation.where(stock_level: level)).to be_empty
        expect(level.reload.reserved_count).to eq(0)
      end

      it 'shortens a line though another line has run out, and trims its hold' do
        level = stock_location.stock_level_or_create(variant)

        expect(described_class.call(cart: cart, items: [{ variant_id: variant.prefixed_id, quantity: 1 }])).to be_success
        expect(cart.reload.line_items.find_by(variant: variant).quantity).to eq(1)
        expect(Spree::StockReservation.where(stock_level: level).sum(:quantity)).to eq(1)
        expect(level.reload.reserved_count).to eq(1)
      end

      # A Reserve that fails part-way has already written the holds it
      # reached. Those writes must not outlive the failure on a kept batch.
      it 'rolls back what a failed Reserve wrote before trimming' do
        other_line = cart.line_items.find_by(variant: variant2)
        other_level = stock_location.stock_level_or_create(variant2).tap { |l| l.update_columns(count_on_hand: 10) }
        other_hold = Spree::StockReservation.create!(stock_level: other_level, line_item: other_line, cart: cart,
                                                     quantity: 1, expires_at: 10.minutes.from_now)
        failing_reserve = double('Reserve')
        allow(failing_reserve).to receive(:call) do |cart:|
          other_hold.reload.update!(quantity: 2)
          Spree::ServiceModule::Result.new(false, cart, Spree::ServiceModule::ResultError.new('short'))
        end
        allow(Spree::StockReservations::Reserve).to receive(:new).and_return(failing_reserve)
        level = stock_location.stock_level_or_create(variant)

        expect(described_class.call(cart: cart, items: [{ variant_id: variant.prefixed_id, quantity: 1 }])).to be_success
        expect(other_hold.reload.quantity).to eq(1)
        expect(other_level.reload.reserved_count).to eq(1)
        expect(Spree::StockReservation.where(stock_level: level).sum(:quantity)).to eq(1)
      end

      it 'keeps a batch that removes a line and adds fewer of it back' do
        line = cart.line_items.find_by(variant: variant)
        result = described_class.call(cart: cart, items: [
          { line_item_id: line.prefixed_id, quantity: 0 },
          { variant_id: variant.prefixed_id, quantity: 2 }
        ])

        expect(result).to be_success
        expect(cart.reload.line_items.find_by(variant: variant).quantity).to eq(2)
      end

      it 'refuses a batch that removes a line and adds more of it back' do
        line = cart.line_items.find_by(variant: variant)
        result = described_class.call(cart: cart, items: [
          { line_item_id: line.prefixed_id, quantity: 0 },
          { variant_id: variant.prefixed_id, quantity: 4 }
        ])

        expect(result).to be_failure
        expect(cart.reload.line_items.find_by(variant: variant).quantity).to eq(3)
      end

      it 'refuses a batch that shortens one line and adds another variant' do
        variant3 = create_variant(sku: 'SKU-3', product: spree_products(:elsewhere))
        stock_location.stock_level_or_create(variant3).update!(count_on_hand: 10, backorderable: false)
        result = described_class.call(cart: cart, items: [
          { variant_id: variant.prefixed_id, quantity: 1 },
          { variant_id: variant3.prefixed_id, quantity: 3 }
        ])

        expect(result).to be_failure
        expect(cart.reload.line_items.find_by(variant: variant).quantity).to eq(3)
        expect(cart.line_items.find_by(variant: variant3)).to be_nil
      end

      # The removal is vetoed, so the cart keeps its line and the other entry
      # grows the variant: judged by the entries alone the batch would shrink.
      it 'refuses a batch whose removal is vetoed while another entry grows the variant' do
        stock_location.stock_level_or_create(variant).update!(count_on_hand: 10)
        kept = cart.line_items.find_by(variant: variant)
        second = Spree::LineItem.create!(cart: cart, order: nil, variant: variant, quantity: 1, price: 10,
                                         metadata: { 'note' => 'second' })
        Spree.hooks.register('carts.upsert_items.validate') { |flow| flow.reject!('keep it') if flow.quantity.zero? }

        result = described_class.call(cart: cart, items: [
          { line_item_id: kept.prefixed_id, quantity: 0 },
          { line_item_id: second.prefixed_id, quantity: 4 }
        ])

        expect(result).to be_failure
        expect(kept.reload.quantity).to eq(3)
        expect(second.reload.quantity).to eq(1)
      ensure
        Spree.hooks.clear!
      end

      it 'still refuses growing a line while another line has run out' do
        result = described_class.call(cart: cart, items: [{ variant_id: variant.prefixed_id, quantity: 4 }])

        expect(result).to be_failure
        expect(cart.reload.line_items.find_by(variant: variant).quantity).to eq(3)
        expect(Spree::StockReservation.where(stock_level: stock_location.stock_level_or_create(variant)).sum(:quantity)).to eq(3)
      end
    end
  end
end
