require 'spec_helper'

module Spree
  RSpec.describe Orders::Create do
    use_record_fixtures

    let(:store) { @default_store }
    let(:user) { spree_customers(:jane) }

    # Real shipping setup so Stock::Coordinator actually produces shipments.
    let(:country) { @default_country }
    let(:state)   { country.states.first }
    let!(:zone)   { Spree::Zone.create!(name: 'Zone 1') }
    let!(:shipping_method) do
      spree_delivery_methods(:ups).tap do |sm|
        sm.calculator.preferred_amount = 5
        sm.calculator.save
      end
    end
    let!(:stock_location) { spree_stock_locations(:shop) }

    let(:product) { spree_products(:lamp) }
    let(:variant) { product.default_variant }

    let(:address_attrs) do
      {
        firstname: 'Jane', lastname: 'Doe',
        address1: '350 Fifth Avenue', city: 'New York',
        zipcode: '10118', phone: '555-555-0199',
        country_code: country.iso, state_abbr: state.abbr
      }
    end

    describe '#call' do
      subject { described_class.call(store: store, customer: user, params: params) }

      context 'without a store' do
        it 'fails' do
          result = described_class.call(store: nil)
          expect(result).to be_failure
          expect(result.value).to eq(:store_is_required)
        end
      end

      context 'with a creating staff member' do
        let(:admin) { spree_admin_users(:admin) }
        let(:params) { { email: 'new@example.com' } }

        it 'stamps created_by' do
          result = described_class.call(store: store, customer: user, created_by: admin, params: params)

          expect(result).to be_success
          expect(result.value.created_by).to eq(admin)
        end
      end

      context 'with minimal params (no items, no address)' do
        let(:params) { { email: 'new@example.com' } }

        it 'creates a draft order with no shipments' do
          expect(subject).to be_success
          order = subject.value
          expect(order).to be_persisted
          expect(order.status).to eq('draft')
          expect(order.shipments).to be_empty
          expect(order.delivery_total).to eq(0)
        end
      end

      context 'with a market' do
        let(:market) do
          create_market(
            countries: [Spree::Country.by_iso('FR')],
            name: 'Europe',
            currency: 'EUR',
            default_locale: 'de',
            tax_inclusive: true,
            store: store
          )
        end
        let(:params) { { email: 'new@example.com', market_id: market.prefixed_id } }

        it "takes the market's currency and default locale" do
          order = subject.value
          expect(order.market).to eq(market)
          expect(order.currency).to eq('EUR')
          expect(order.locale).to eq('de')
        end

        context 'and one of its languages' do
          before { market.update!(supported_locales: %w[de fr]) }

          let(:params) { { email: 'new@example.com', market_id: market.prefixed_id, locale: 'fr' } }

          it 'keeps the given language' do
            expect(subject.value.locale).to eq('fr')
          end
        end

        context 'and no market, only its currency' do
          let(:params) { { email: 'new@example.com', currency: 'EUR' } }

          before { market }

          it 'places the order in a market that sells the currency' do
            expect(subject.value.market).to eq(market)
          end
        end

        context 'and a currency the market does not use' do
          let(:params) { { email: 'new@example.com', market_id: market.prefixed_id, currency: 'USD' } }

          it 'refuses the order' do
            expect { subject }.not_to change(Spree::Order, :count)
            expect(subject).to be_failure
            expect(subject.value.errors[:currency]).to be_present
          end
        end

        context 'and a language the market does not offer' do
          let(:params) { { email: 'new@example.com', market_id: market.prefixed_id, locale: 'ja' } }

          it 'refuses the order' do
            expect(subject).to be_failure
            expect(subject.value.errors[:locale]).to be_present
          end
        end
      end

      context 'with use_shipping' do
        let(:params) { { email: 'new@example.com', shipping_address: address_attrs, use_shipping: true } }

        it 'copies the shipping address to the billing address' do
          order = subject.value
          expect(order.bill_address).to be_present
          expect(order.bill_address).to eq(order.ship_address)
        end
      end

      context 'with items but no shipping address' do
        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 2 }]
          }
        end

        it 'does not build shipments — total reflects only items' do
          expect(subject).to be_success
          order = subject.value
          expect(order.line_items.count).to eq(1)
          expect(order.shipments).to be_empty
          expect(order.delivery_total).to eq(0)
          expect(order.total).to eq(order.item_total)
        end
      end

      context 'with shipping address but no items' do
        let(:params) do
          {
            email: 'new@example.com',
            shipping_address: address_attrs
          }
        end

        it 'does not build shipments' do
          expect(subject).to be_success
          order = subject.value
          expect(order.ship_address).to be_present
          expect(order.shipments).to be_empty
          expect(order.delivery_total).to eq(0)
        end
      end

      context 'happy path: items + shipping address' do
        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 2 }],
            shipping_address: address_attrs
          }
        end

        it 'creates shipments and rolls delivery cost into the order total' do
          expect(subject).to be_success
          order = subject.value

          expect(order.line_items.count).to eq(1)
          expect(order.shipments).not_to be_empty
          expect(order.fulfillments.first.shipping_rates).not_to be_empty
          expect(order.fulfillments.first.selected_shipping_rate).to be_present

          expect(order.delivery_total).to eq(5)
          expect(order.total).to eq(order.item_total + order.delivery_total + order.adjustment_total)
        end

        it 'persists the totals to the database' do
          subject
          order = subject.value.reload
          expect(order.delivery_total).to eq(5)
          expect(order.total).to eq(order.item_total + 5 + order.adjustment_total)
        end
      end

      context 'when delivery is not required' do
        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 1 }],
            shipping_address: address_attrs
          }
        end

        before do
          allow_any_instance_of(Spree::Order).to receive(:delivery_step_required?).and_return(false)
        end

        it 'does not build shipments' do
          expect(subject).to be_success
          expect(subject.value.shipments).to be_empty
          expect(subject.value.delivery_total).to eq(0)
        end
      end

      context 'with a free-shipping coupon code' do
        let!(:promotion) do
          Spree::Promotion.create!(name: 'Free shipping', code: 'SHIP10', starts_at: 1.hour.ago, store: store).
            tap { |promotion| Spree::Promotion::Actions::FreeShipping.create!(promotion: promotion) }
        end

        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 1 }],
            shipping_address: address_attrs,
            coupon_code: 'SHIP10'
          }
        end

        it 'builds shipments first, then the free-shipping promo cancels the delivery cost' do
          expect(subject).to be_success
          order = subject.value

          # Shipments still exist, gross cost is still 5 (cost column on the shipment)
          expect(order.shipments.size).to eq(1)
          expect(order.delivery_total).to eq(5)

          # Promo created a -5 adjustment on the shipment
          shipment = order.fulfillments.first
          expect(shipment.adjustment_total).to eq(-5)
          expect(shipment.discounts.promotion.size).to eq(1)
          expect(order.fulfillment_discount).to eq(5)

          # Promotion is associated with the order
          expect(order.promotions).to include(promotion)

          # Customer-visible total is item_total only — free shipping nets out
          expect(order.total).to eq(order.item_total)
        end
      end

      context 'with a batch coupon code the order does not qualify for yet' do
        let!(:promotion) do
          Spree::Promotion.create!(
            name: 'Ten off a thousand', multi_codes: true, number_of_codes: 1, kind: :coupon_code,
            starts_at: 1.hour.ago, store: store
          ).tap do |promotion|
            Spree::Promotion::Rules::ItemTotal.create!(
              promotion: promotion,
              preferred_operator_min: 'gte', preferred_amount_min: 1_000,
              preferred_operator_max: 'lte', preferred_amount_max: 1_100
            )
            Spree::Promotion::Actions::CreateAdjustment.create!(
              promotion: promotion, calculator: Spree::Calculator::FlatRate.new(preferred_amount: 10)
            )
          end
        end
        let(:coupon_code) { promotion.coupon_codes.first }

        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 1 }],
            coupon_code: coupon_code.code
          }
        end

        it 'leaves the code free for others' do
          expect(subject).to be_success
          expect(subject.value.read_attribute(:coupon_code)).to be_nil
          expect(coupon_code.reload.holder).to be_nil
        end
      end

      context 'with a coupon code whose item total rule the items meet' do
        let!(:promotion) do
          create(:promotion_with_item_total_rule, :with_order_adjustment, code: 'BIG10', store: store, item_total_threshold_amount: 10)
        end

        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 1 }],
            coupon_code: 'BIG10'
          }
        end

        it 'applies it' do
          expect(subject).to be_success
          expect(subject.value.promotions).to include(promotion)
          expect(subject.value.discount_total).to eq(-10)
        end
      end

      context 'with an automatic free-shipping promotion (no coupon code)' do
        let!(:promotion) do
          Spree::Promotion.create!(name: 'Free shipping', kind: :automatic, starts_at: 1.hour.ago, store: store).
            tap { |promotion| Spree::Promotion::Actions::FreeShipping.create!(promotion: promotion) }
        end

        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 1 }],
            shipping_address: address_attrs
          }
        end

        it 'applies the promotion during shipment building, even without a coupon code' do
          expect(subject).to be_success
          order = subject.value

          shipment = order.fulfillments.first
          expect(shipment).to be_present
          expect(shipment.adjustment_total).to eq(-5)
          expect(order.fulfillment_discount).to eq(5)
          expect(order.total).to eq(order.item_total)
        end
      end

      context 'with an automatic whole-order promotion for a customer group' do
        let(:customer_group) { create(:customer_group, store: store) }
        let!(:promotion) do
          create(:promotion, code: nil, kind: :automatic, store: store).tap do |promotion|
            Spree::Promotion::Rules::CustomerGroup.create!(promotion: promotion, preferred_customer_group_ids: [customer_group.id])
            calculator = Spree::Calculator::FlatPercentItemTotal.new(preferred_flat_percent: 10)
            Spree::Promotion::Actions::CreateAdjustment.create!(calculator: calculator, promotion: promotion)
          end
        end

        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 1 }]
          }
        end

        it 'applies it to an order for a customer in the group' do
          create(:customer_group_user, customer_group: customer_group, customer: user)

          expect(subject).to be_success
          order = subject.value

          expect(order.promotions).to include(promotion)
          expect(order.discount_total).to eq(-(order.item_total * 10 / 100).round(2))
          expect(order.total).to eq(order.item_total + order.discount_total)
        end

        it 'leaves an order for a customer outside the group alone' do
          expect(subject).to be_success
          order = subject.value

          expect(order.promotions).to be_empty
          expect(order.discount_total).to eq(0)
        end
      end

      context 'with an item not published on the channel' do
        let(:unpublished_product) do
          spree_products(:chair).tap { |p| p.product_publications.destroy_all }
        end
        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: unpublished_product.default_variant.prefixed_id, quantity: 1 }]
          }
        end

        it 'does not create the order' do
          expect { subject }.to raise_error(ActiveRecord::RecordNotFound)
          expect(Spree::Order.where(email: 'new@example.com')).to be_empty
        end
      end

      # On a new order there is no line to remove, so zero would be dropped
      # without a word and leave an empty draft.
      context 'with an item at quantity zero' do
        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 0 }]
          }
        end

        it 'refuses the order and saves nothing' do
          expect { subject }.not_to change(Spree::Order, :count)
          expect(subject).to be_failure
          expect(subject.error.to_s).to eq('Quantity must be at least 1 (item 1)')
        end
      end

      context 'with a quantity that is not a number' do
        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: variant.prefixed_id, quantity: 1 }, { variant_id: variant.prefixed_id, quantity: true }]
          }
        end

        it 'refuses the order and names the item' do
          expect { subject }.not_to change(Spree::Order, :count)
          expect(subject.error.to_s).to eq('Quantity must be at least 1 (item 2)')
        end
      end

      context 'with a quantity that only starts with a number' do
        let(:params) { { email: 'new@example.com', items: [{ variant_id: variant.prefixed_id, quantity: '1abc' }] } }

        it 'refuses the order' do
          expect { subject }.not_to change(Spree::Order, :count)
          expect(subject.error.to_s).to eq('Quantity must be at least 1 (item 1)')
        end
      end

      context 'with a quantity sent as a string of digits' do
        let(:params) { { email: 'new@example.com', items: [{ variant_id: variant.prefixed_id, quantity: '2' }] } }

        it 'creates the order with that quantity' do
          expect(subject).to be_success
          expect(subject.value.line_items.first.quantity).to eq(2)
        end
      end

      context 'when add_items fails because the variant is out of stock' do
        # The product's stock levels are +backorderable: true+ by default. Strip both so the LineItem +quantity_available+ validation
        # fires and UpsertItems returns a failing line_item.
        let(:out_of_stock_product) do
          spree_products(:shirt).tap do |p|
            p.default_variant.stock_levels.update_all(count_on_hand: 0, backorderable: false)
          end
        end
        let(:params) do
          {
            email: 'new@example.com',
            items: [{ variant_id: out_of_stock_product.default_variant.prefixed_id, quantity: 1 }]
          }
        end

        it 'returns a failure result' do
          expect(subject).to be_failure
        end

        it 'propagates the failing record errors onto the order so the controller renders 422 with content' do
          order = subject.value
          expect(order).to be_a(Spree::Order)
          expect(order.errors[:base]).not_to be_empty
        end

        it 'rolls back the order so no draft is persisted on failure' do
          expect { subject }.not_to change(Spree::Order, :count)
        end
      end
    end

    describe 'addresses on an order for a company' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
      let(:division) { Spree::Company.create!(name: 'Acme Corp 2', store: store, kind: 'division', parent: company) }
      let(:headquarters) do
        Spree::Address.create!(
          address1: '1 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 1',
          owner: company
        )
      end

      it 'accepts a site from the company address book' do
        result = described_class.call(
          store: store, customer: user,
          params: { company_id: company.prefixed_id, shipping_address_id: headquarters.prefixed_id }
        )

        expect(result).to be_success
        expect(result.value.ship_address_id).to eq(headquarters.id)
      end

      it 'accepts a site the purchase node inherits from its parent' do
        result = described_class.call(
          store: store, customer: user,
          params: { company_id: division.prefixed_id, shipping_address_id: headquarters.prefixed_id }
        )

        expect(result).to be_success
        expect(result.value.ship_address_id).to eq(headquarters.id)
      end

      it 'refuses a site belonging to another company' do
        outsider = Spree::Address.create!(
          address1: '2 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 2',
          owner: Spree::Company.create!(name: 'Acme Corp 3', store: store)
        )

        result = described_class.call(
          store: store, customer: user,
          params: { company_id: company.prefixed_id, shipping_address_id: outsider.prefixed_id }
        )

        expect(result).to be_success
        expect(result.value.ship_address_id).to be_nil
      end

      # Deliberately a company site without a person's name: a company
      # address names the business and not a person, which is what broke the
      # copy the order keeps of it.
      describe 'use_customer_default_address' do
        before do
          company.update!(default_bill_address: headquarters, default_ship_address: headquarters)
        end

        it 'copies the company defaults rather than the buyer\'s own' do
          user.update!(bill_address: create_address(
            address1: '3 Lovely Street',
            owner: user
          ), ship_address: create_address(address1: '4 Lovely Street', owner: user))

          result = described_class.call(
            store: store, customer: user,
            params: { company_id: company.prefixed_id, use_customer_default_address: true }
          )

          expect(result).to be_success
          expect(result.value.ship_address.address1).to eq(headquarters.address1)
          expect(result.value.ship_address_id).not_to eq(headquarters.id)
        end

        # Inherited for prefill the same way it is for selection.
        it 'reaches the parent node\'s default when the division holds none' do
          result = described_class.call(
            store: store, customer: user,
            params: { company_id: division.prefixed_id, use_customer_default_address: true }
          )

          expect(result).to be_success
          expect(result.value.bill_address.address1).to eq(headquarters.address1)
        end

        it 'copies nothing when the flag is sent as the string "false"' do
          result = described_class.call(
            store: store, customer: user,
            params: { company_id: company.prefixed_id, use_customer_default_address: 'false' }
          )

          expect(result).to be_success
          expect(result.value.ship_address).to be_nil
          expect(result.value.bill_address).to be_nil
        end

        it 'leaves the slots empty rather than falling back to the buyer' do
          company.update!(default_bill_address: nil, default_ship_address: nil)
          user.update!(bill_address: create_address(address1: '5 Lovely Street', owner: user))

          result = described_class.call(
            store: store, customer: user,
            params: { company_id: company.prefixed_id, use_customer_default_address: true }
          )

          expect(result).to be_success
          expect(result.value.bill_address).to be_nil
        end

        it 'uses the buyer\'s own defaults when no company is named' do
          Spree::CompanyMembership.create!(company: company, customer: user)
          own_address = create_address(address1: '6 Lovely Street', owner: user)
          user.update!(bill_address: own_address, ship_address: own_address)

          result = described_class.call(
            store: store, customer: user,
            params: { use_customer_default_address: true }
          )

          expect(result).to be_success
          expect(result.value.ship_address.address1).to eq(own_address.address1)
          expect(result.value.bill_address.address1).to eq(own_address.address1)
        end
      end
    end

    # Same signed-id state as the storefront's, one step further along: without
    # handling this it is an unhandled 500 on the Admin API.
    describe 'a purchase order document whose upload never completed' do
      let(:orphan_blob) do
        ActiveStorage::Blob.create_before_direct_upload!(
          filename: 'po.pdf', byte_size: 12, checksum: 'x' * 22,
          content_type: 'application/pdf', service_name: Spree.private_storage_service_name
        )
      end

      it 'fails with a readable message rather than raising' do
        result = nil
        expect {
          result = described_class.call(
            store: store, params: { email: 'buyer@example.com', po_document_signed_id: orphan_blob.signed_id }
          )
        }.not_to raise_error

        expect(result).to be_failure
        expect(result.error.to_s).to include(I18n.t('spree.po_document_upload_incomplete'))
      end
    end
  end
end
