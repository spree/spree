require 'spec_helper'

module Spree
  module PromotionHandler
    describe Coupon, type: :model do
      use_record_fixtures

      subject { Coupon.new(order) }

      let(:store) { @default_store }
      let(:order) { double('Order', coupon_code: '10off', store: store).as_null_object }

      # Tops an order or cart up to three lines of 10 each.
      def with_three_lines(purchase)
        %i[shirt cap].first(3 - purchase.line_items.size).each do |variant|
          purchase.line_items.create!(variant: spree_variants(variant), quantity: 1, price: 10)
        end
        purchase.recalculate_totals!
        purchase
      end

      def per_item_promotion(code, amount)
        Spree::Promotion.create!(name: 'Promo', code: code, starts_at: 1.hour.ago).tap do |promotion|
          Promotion::Actions::CreateItemAdjustments.create!(
            promotion: promotion, calculator: Calculator::FlatRate.new(preferred_amount: amount)
          )
        end
      end

      context 'coupon code promotion doesnt exist' do
        before { Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'promo', code: nil, kind: :automatic) }

        it 'doesnt fetch any promotion' do
          expect(subject.promotion).to be_blank
        end

        context 'with no actions defined' do
          before { Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'promo', code: '10off') }

          it 'populates error message' do
            subject.apply
            expect(subject.error).to eq I18n.t('spree.coupon_code_not_found')
          end
        end
      end

      context 'existing coupon code promotion' do
        let!(:promotion) { per_item_promotion('10off', 10) }

        it 'fetches with given code' do
          expect(subject.promotion).to eq promotion
        end

        context 'with a per-item adjustment action' do
          let(:order) { with_three_lines(spree_orders(:draft_pair)) }

          context 'right coupon given' do
            context 'with correct coupon code casing' do
              before { allow(order).to receive_messages coupon_code: '10off' }

              it 'successfully activates promo' do
                expect(order.total).to eq(130)
                subject.apply
                expect(subject.success).to be_present
                order.line_items.each do |line_item|
                  expect(line_item.discounts.count).to eq(1)
                end
                # Ensure that applying the adjustment actually affects the order's total!
                expect(order.reload.total).to eq(100)
              end

              it 'coupon already applied to the order' do
                subject.apply
                expect(subject.success).to be_present
                subject.apply
                expect(subject.error).to eq I18n.t('spree.coupon_code_already_applied')
              end
            end

            # Regression test for #4211
            context 'with incorrect coupon code casing' do
              before { allow(order).to receive_messages coupon_code: '10OFF' }

              it 'successfully activates promo' do
                expect(order.total).to eq(130)
                subject.apply
                expect(subject.success).to be_present
                order.line_items.each do |line_item|
                  expect(line_item.discounts.count).to eq(1)
                end
                # Ensure that applying the adjustment actually affects the order's total!
                expect(order.reload.total).to eq(100)
              end
            end
          end

          context 'coexists with a non coupon code promo' do
            let!(:order) { spree_orders(:empty) }

            before do
              allow(order).to receive_messages coupon_code: '10off'
              calculator = Calculator::FlatRate.new(preferred_amount: 10)
              general_promo = Spree::Promotion.create!(
                code: 'CODE-3',
                starts_at: 1.hour.ago,
                name: 'General Promo',
                store: order.store
              )
              Promotion::Actions::CreateItemAdjustments.create(promotion: general_promo, calculator: calculator) # general_action

              Spree::Orders::AddItem.call(order: order, variant: spree_variants(:large_mug))
            end

            # regression spec for #4515
            it 'successfully activates promo' do
              subject.apply
              expect(subject).to be_successful
            end
          end
        end

        context 'with a free-shipping adjustment action' do
          let!(:action) { Promotion::Actions::FreeShipping.create(promotion: promotion) }

          context 'right coupon code given' do
            let(:order) { with_three_lines(spree_orders(:draft_pair)) }

            before { allow(order).to receive_messages coupon_code: '10off' }

            it 'successfully activates promo' do
              expect(order.total).to eq(130)
              subject.apply
              expect(subject.success).to be_present

              expect(order.fulfillment_discounts.count).to eq(1)
            end
          end
        end

        context 'with a whole-order adjustment action' do
          let!(:action) { Promotion::Actions::CreateAdjustment.create(promotion: promotion, calculator: calculator) }

          context 'right coupon given' do
            let(:order) { spree_orders(:draft) }
            let(:calculator) { Calculator::FlatRate.new(preferred_amount: 10) }

            before do
              allow(order).to receive_messages(coupon_code: '10off')
            end

            it 'successfully activates promo and distributes the discount to line items' do
              subject.apply
              expect(subject.success).to be_present
              expect(order.discounts.count).to eq(1)
              expect(order.discounts.sum(:amount)).to eq(-10)
            end

            it 'coupon fails to activate' do
              allow_any_instance_of(Spree::Promotion).to receive(:activate).and_return false
              subject.apply
              expect(subject.error).to eq I18n.t('spree.coupon_code_unknown_error')
            end

            context 'when the a new coupon is less good' do
              let!(:promotion_5) do
                Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'promo', code: '5off').tap do |promotion|
                  Promotion::Actions::CreateAdjustment.create!(
                    promotion: promotion, calculator: Calculator::FlatRate.new(preferred_amount: 5)
                  )
                end
              end

              it 'notifies of better deal' do
                subject.apply
                allow(order).to receive_messages(coupon_code: '5off')
                coupon = Coupon.new(order).apply
                expect(coupon.error).to eq I18n.t('spree.coupon_code_better_exists')
              end
            end
          end
        end

        context 'for an order with taxable line items' do
          let!(:order)         { spree_orders(:empty) }
          let!(:tax_category)  { Spree::TaxCategory.create!(name: 'Taxable Foo') }
          let!(:rate)          do
            Spree::TaxRate.create!(
              name: 'Tax Rate 1',
              amount: 0.10,
              tax_category: tax_category,
              country_code: @default_country&.iso
            )
          end

          context 'and the product price is less than promo discount' do
            let(:product_list) do
              Array.new(3) do
                create_product(
                  name: "Product #{SecureRandom.hex(3)}",
                  sku: "PRODUCT-#{SecureRandom.hex(3)}",
                  tax_category: tax_category,
                  prices: [{ currency: 'USD', amount: 9.0 }]
                )
              end
            end

            before { product_list.each { |item| Spree::Orders::AddItem.call(order: order, variant: item.default_variant) } }

            it 'successfully applies the promo' do
              # 3 * (9 + 0.9)
              expect(order.total).to eq(29.7)
              order.coupon_code = '10off'
              subject.apply
              expect(subject.success).to be_present
              # 3 * ((9 - [9,10].min) + 0)
              expect(order.reload.total).to eq(0)
              expect(order.additional_tax_total).to eq(0)
            end
          end

          context 'and the product price is greater than promo discount' do
            let(:product_list) do
              Array.new(3) do
                create_product(
                  name: "Product #{SecureRandom.hex(3)}",
                  sku: "PRODUCT-#{SecureRandom.hex(3)}",
                  tax_category: tax_category,
                  prices: [{ currency: 'USD', amount: 11.0 }]
                )
              end
            end

            before { product_list.each { |item| Spree::Orders::AddItem.call(order: order, variant: item.default_variant, quantity: 2) } }

            it 'successfully applies the promo' do
              # 3 * (22 + 2.2)
              expect(order.total.to_f).to eq(72.6)
              order.coupon_code = '10off'
              subject.apply
              expect(subject.success).to be_present
              # 3 * ( (22 - 10) + 1.2)
              expect(order.reload.total).to eq(39.6)
              expect(order.additional_tax_total).to eq(3.6)
            end
          end

          context 'and multiple quantity per line item' do
            let(:promotion)    { per_item_promotion('20off', 20) }
            let(:product_list) do
              Array.new(3) do
                create_product(
                  name: "Product #{SecureRandom.hex(3)}",
                  sku: "PRODUCT-#{SecureRandom.hex(3)}",
                  tax_category: tax_category,
                  prices: [{ currency: 'USD', amount: 10.0 }]
                )
              end
            end

            before do
              product_list.each { |item| Spree::Orders::AddItem.call(order: order, variant: item.default_variant, quantity: 2) }
            end

            it 'successfully applies the promo' do
              # 3 * ((2 * 10) + 2.0)
              expect(order.total.to_f).to eq(66)
              order.coupon_code = '20off'
              subject.apply
              expect(subject.success).to be_present
              # 0
              expect(order.reload.total).to eq(0)
              expect(order.additional_tax_total).to eq(0)
            end
          end
        end

        context 'with a CreateLineItems action' do
          let!(:variant) { spree_variants(:large_mug) }
          let!(:action) { Promotion::Actions::CreateLineItems.create(promotion: promotion) }
          let(:order) { spree_orders(:empty) }

          before do
            action.promotion_action_line_items.create(
              variant: variant,
              quantity: 1
            )
            allow(order).to receive_messages(coupon_code: '10off')
          end

          it 'successfully activates promo' do
            subject.apply
            expect(subject.success).to be_present
            expect(order.line_items.pluck(:variant_id)).to include(variant.id)
          end
        end
      end

      context 'with coupon codes' do
        let!(:user) { spree_customers(:jane) }
        let(:calculator) { Calculator::FlatRate.new(preferred_amount: 10) }
        let(:flat_percent_calculator) { Calculator::FlatPercentItemTotal.new(preferred_flat_percent: 10) }
        let(:order) do
          with_three_lines(spree_orders(:draft_pair).tap { |order| order.update!(customer: user) })
        end
        let!(:promotion) do
          Spree::Promotion.create!(
            starts_at: 1.hour.ago,
            name: 'promo',
            code: nil,
            multi_codes: true,
            number_of_codes: 1
          )
        end
        let!(:coupon_code) { promotion.coupon_codes.first }
        let!(:action) { Spree::Promotion::Actions::CreateItemAdjustments.create(promotion: promotion, calculator: calculator) }

        context 'valid coupon' do
          before { order.coupon_code = coupon_code.code }

          it 'successfully activates promo' do
            expect(order.total).to eq(130)
            subject.apply
            expect(subject.success).to be_present

            expect(coupon_code.reload).to be_unused
            expect(coupon_code.order).to eq(order)

            order.line_items.each do |line_item|
              expect(line_item.discounts.count).to eq(1)
            end
            expect(order.reload.total).to eq(100)
          end

          context 'with used coupon code' do
            before { coupon_code.update!(state: :used) }

            it 'does not activate promo' do
              subject.apply

              expect(subject.success).to be_nil
              expect(subject.error).to eq I18n.t('spree.coupon_code_used')
            end
          end

          context 'when an abandoned cart holds the code' do
            let(:cart) { with_three_lines(spree_carts(:filled)) }

            before do
              cart.coupon_code = coupon_code.code
              Coupon.new(cart).apply
            end

            it 'moves the code and its discount to the order presenting it' do
              expect(cart.reload.discount_total).to be_negative

              subject.apply

              expect(subject.success).to be_present
              expect(coupon_code.reload).to be_unused
              expect(coupon_code.holder).to eq(order)
              expect(order.reload.total).to eq(100)

              expect(cart.reload.discount_total).to be_zero
              expect(cart.promotions).to be_empty
            end

            it 'tells the cart that lost the code on its next read' do
              subject.apply
              cart.reload.warnings = [{ code: 'line_item_removed' }]

              cart.remove_unavailable_coupon_code!

              expect(cart.read_attribute(:coupon_code)).to be_nil
              expect(cart.warnings).to contain_exactly(
                { code: 'line_item_removed' },
                { code: 'coupon_code_unavailable', message: I18n.t('spree.coupon_code_unavailable') }
              )
            end

            it 'leaves the code alone while the cart is completing' do
              cart.reload.update_columns(completing_at: Time.current)
              Spree::CouponCode.where(cart_id: cart.id).update_all(order_id: order.id, cart_id: nil)

              cart.remove_unavailable_coupon_code!

              expect(cart.read_attribute(:coupon_code)).to eq(coupon_code.code)
              expect(cart.discount_total).to be_negative
              expect(cart.warnings).to be_empty
            end

            it 'keeps the code on a cart that is checking out' do
              cart.update_columns(completing_at: Time.current)

              subject.apply

              expect(subject.error).to eq I18n.t('spree.coupon_code_used')
              expect(coupon_code.reload.holder).to eq(cart)
              expect(order.reload.total).to eq(130)
              expect(order.promotions).to be_empty
            end
          end

          context 'when a draft order holds the code' do
            let(:draft_order) { with_three_lines(spree_orders(:other_draft)) }

            before { coupon_code.apply_order!(draft_order) }

            it 'keeps the code on the draft order' do
              subject.apply

              expect([subject.status_code, subject.error]).to eq([:coupon_code_used, I18n.t('spree.coupon_code_used')])
              expect(coupon_code.reload.holder).to eq(draft_order)
              expect(order.reload.total).to eq(130)
            end
          end

          describe '#remove' do
            before do
              subject.apply
              order.reload
            end

            it 'removes the promotion' do
              expect(order.total).to eq(100)

              subject.remove(coupon_code.code)
              expect(subject.success).to be_present

              expect(order.reload.total).to eq(130)

              expect(coupon_code.reload).to be_unused
              expect(coupon_code.order).to be_nil

              expect(order.promotions).to be_empty
              expect(order.line_item_discounts).to be_empty
            end

            it 'touches the promotion' do
              expect { subject.remove(coupon_code.code) }.to change { promotion.reload.updated_at }
            end
          end
        end
      end

      context 'number of usages for' do
        let!(:user) { spree_customers(:jane) }
        let(:calculator) { Calculator::FlatRate.new(preferred_amount: 10) }
        let(:order) { with_three_lines(spree_orders(:draft_pair).tap { |order| order.update!(customer: user) }) }
        subject { Spree::PromotionHandler::Coupon.new(order) }

        context 'one common promotion code' do
          let!(:promotion) { Spree::Promotion.create!(starts_at: 1.hour.ago, name: 'promo', code: '10off', usage_limit: 1) }
          let!(:action) do
            Spree::Promotion::Actions::CreateItemAdjustments.create(promotion: promotion,
                                                                    calculator: calculator)
          end
          let!(:order_2) { with_three_lines(spree_orders(:draft).tap { |order| order.update!(customer: user) }) }
          let!(:subject_2) { Spree::PromotionHandler::Coupon.new(order_2) }

          before do
            order.coupon_code = '10off'
            order_2.coupon_code = '10off'
          end

          it 'hits max usage once an order using it is placed' do
            subject.apply
            expect(subject.successful?).to be true
            order.update_columns(status: 'placed', completed_at: Time.current)
            subject_2.apply
            expect(subject_2.successful?).to be false
            expect(subject_2.error).to eq I18n.t('spree.coupon_code_max_usage')
          end

          it 'does not count a staff draft that has not been placed' do
            subject.apply
            expect(subject.successful?).to be true
            subject_2.apply
            expect(subject_2.successful?).to be true
          end
        end

        context 'one-time unique promotion codes' do
          let!(:order_2) { with_three_lines(spree_orders(:draft).tap { |order| order.update!(customer: user) }) }
          let!(:subject_2) { Spree::PromotionHandler::Coupon.new(order_2) }
          let!(:promotion) do
            Spree::Promotion.create!(
              starts_at: 1.hour.ago,
              name: 'promo',
              code: nil,
              usage_limit: 1,
              multi_codes: true,
              number_of_codes: 2
            )
          end

          before do
            promotion.coupon_codes[0].update!(code: 'first_one_time_code')
            promotion.coupon_codes[1].update!(code: 'second_one_time_code')
          end

          let!(:action) do
            Spree::Promotion::Actions::CreateItemAdjustments.create(promotion: promotion,
                                                                    calculator: calculator)
          end

          it 'promotion can be used as many times as it has coupon codes' do
            order.coupon_code = 'first_one_time_code'
            subject.apply
            expect(subject.successful?).to be true
            # Simulate the order has been completed so the coupon code is marked as used
            Spree::CouponCodes::CouponCodesHandler.new(order: order).use_all_codes

            coupon = Spree::CouponCode.find_by(code: 'first_one_time_code')
            expect(coupon.state).to eq 'used'
            expect(coupon.order).to eq order

            order_2.coupon_code = 'second_one_time_code'
            subject_2.apply
            expect(subject_2.successful?).to be true
            # Simulate the order has been completed so the coupon code is marked as used
            Spree::CouponCodes::CouponCodesHandler.new(order: order_2).use_all_codes

            coupon = Spree::CouponCode.find_by(code: 'second_one_time_code')
            expect(coupon.state).to eq 'used'
            expect(coupon.order).to eq order_2
          end
        end
      end
    end
  end
end
