require 'spec_helper'

describe Spree::DeliveryRate, type: :model do
  use_record_fixtures

  def create_free_shipping_promotion
    Spree::Promotion.create!(name: 'Free Shipping', code: 'freeship', kind: :coupon_code, starts_at: 1.hour.ago).tap do |promotion|
      Spree::Promotion::Actions::FreeShipping.create!(promotion: promotion)
    end
  end

  describe '#name' do
    it 'prefers the rate-level name set by the estimator' do
      rate = Spree::DeliveryRate.new(
        fulfillment: spree_fulfillments(:empty_parcel),
        cost: BigDecimal(10),
        delivery_method: delivery_method,
        name: 'UPS Ground'
      )

      expect(rate.name).to eq('UPS Ground')
    end

    it 'falls back to the delivery method name for calculator rates' do
      rate = Spree::DeliveryRate.new(
        fulfillment: spree_fulfillments(:empty_parcel),
        cost: BigDecimal(10),
        delivery_method: delivery_method,
        name: nil
      )

      expect(rate.name).to eq(delivery_method.name)
    end
  end
  let(:shipment) { spree_fulfillments(:empty_parcel) }
  let(:delivery_method) do
    Spree::DeliveryMethod.create!(
      name: 'UPS Ground 1',
      calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)
    )
  end
  let(:shipping_rate) do
    Spree::DeliveryRate.new shipment: shipment,
                            delivery_method: delivery_method,
                            cost: 10
  end

  describe '#tax_inclusive?' do
    it "follows the market of the fulfillment's cart or order" do
      rate = Spree::DeliveryRate.new(fulfillment: shipment, delivery_method: delivery_method, cost: 10)
      allow(shipment.owner).to receive(:tax_inclusive?).and_return(true)

      expect(rate).to be_tax_inclusive
    end
  end

  context '#display_price' do
    context 'when tax included in price' do
      before { allow(shipping_rate).to receive(:tax_inclusive?).and_return(true) }

      let(:default_tax_rate) do
        Spree::TaxRate.create!(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 1'),
          name: 'VAT',
          amount: 0.1,
          country_code: @default_country&.iso
        )
      end

      context 'when the rate taxes the home country' do
        before { shipping_rate.tax_rate = default_tax_rate }

        it 'shows correct tax amount' do
          expect(shipping_rate.display_price.to_s).
            to eq("$10.00 (incl. $0.91 #{default_tax_rate.name})")
        end

        context 'when cost is zero' do
          before do
            shipping_rate.cost = 0
          end

          it 'shows no tax amount' do
            expect(shipping_rate.display_price.to_s).to eq('$0.00')
          end
        end
      end

      context 'when the rate taxes another country' do
        let(:non_default_tax_rate) do
          Spree::TaxRate.create!(
            tax_category: Spree::TaxCategory.create!(name: 'Tax Category 2'),
            name: 'VAT',
            amount: 0.2,
            country_code: Spree::Country.by_iso('FR')&.iso
          )
        end

        before { shipping_rate.tax_rate = non_default_tax_rate }

        it "deducts the other country's VAT from the calculated shipping rate" do
          expect(shipping_rate.display_price.to_s).
            to eq("$10.00 (incl. $1.67 #{non_default_tax_rate.name})")
        end
      end
    end

    context 'when tax is additional to price' do
      let(:tax_rate) do
        Spree::TaxRate.create!(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 3'),
          country_code: 'US',
          name: 'Sales Tax',
          amount: 0.1
        )
      end

      before { shipping_rate.tax_rate = tax_rate }

      it 'shows correct tax amount' do
        expect(shipping_rate.display_price.to_s).
          to eq("$10.00 (+ $1.00 #{tax_rate.name})")
      end
    end

    context 'when the currency is JPY' do
      let(:shipping_rate) { Spree::DeliveryRate.new(cost: 205) }

      before { allow(shipping_rate).to receive_messages(currency: 'JPY') }

      it 'displays the price in yen' do
        expect(shipping_rate.display_price.to_s).to eq('¥205')
      end
    end

    context 'when tax rate is not shown in label' do
      let(:tax_rate) do
        Spree::TaxRate.create!(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 4'),
          country_code: 'US',
          name: 'Sales Tax',
          amount: 0.1,
          show_rate_in_label: false
        )
      end

      before { shipping_rate.tax_rate = tax_rate }

      it 'shows no tax amount' do
        expect(shipping_rate.display_price.to_s).to eq('$10.00')
      end
    end
  end

  # Regression test for #3829
  context '#delivery_method' do
    it 'can be retrieved even when deleted' do
      delivery_method.update_column(:deleted_at, Time.current)
      shipping_rate.save
      shipping_rate.reload
      expect(shipping_rate.delivery_method).to eq(delivery_method)
    end
  end

  context '#tax_rate' do
    let!(:tax_rate) do
      Spree::TaxRate.create!(
        tax_category: Spree::TaxCategory.create!(name: 'Tax Category 5'),
        name: 'Tax Rate 5',
        country_code: 'US',
        amount: 0.1
      )
    end

    before do
      shipping_rate.tax_rate = tax_rate
    end

    it 'can be retrieved even when deleted' do
      tax_rate.update_column(:deleted_at, Time.current)
      shipping_rate.save
      shipping_rate.reload
      expect(shipping_rate.tax_rate).to eq(tax_rate)
    end
  end

  describe '#additional_tax_total' do
    context 'without tax rate' do
      it 'returns 0' do
        expect(shipping_rate.additional_tax_total).to eq(0)
      end
    end

    context 'with tax included in price' do
      let(:tax_rate) do
        Spree::TaxRate.create!(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 6'),
          name: 'Tax Rate 6',
          country_code: 'US',
          amount: 0.1
        )
      end

      before do
        shipping_rate.tax_rate = tax_rate
        allow(shipping_rate).to receive(:tax_inclusive?).and_return(true)
      end

      it 'returns 0' do
        expect(shipping_rate.additional_tax_total).to eq(0)
      end
    end

    context 'with tax additional to price' do
      let(:tax_rate) do
        Spree::TaxRate.create!(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 7'),
          name: 'Tax Rate 7',
          country_code: 'US',
          amount: 0.1
        )
      end

      before { shipping_rate.tax_rate = tax_rate }

      it 'returns the tax amount' do
        expect(shipping_rate.additional_tax_total).to eq(shipping_rate.tax_amount)
      end
    end
  end

  describe '#included_tax_total' do
    context 'without tax rate' do
      it 'returns 0' do
        expect(shipping_rate.included_tax_total).to eq(0)
      end
    end

    context 'with tax included in price' do
      let(:tax_rate) do
        Spree::TaxRate.create!(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 8'),
          name: 'Tax Rate 8',
          country_code: 'US',
          amount: 0.1
        )
      end

      before do
        shipping_rate.tax_rate = tax_rate
        allow(shipping_rate).to receive(:tax_inclusive?).and_return(true)
      end

      it 'returns the tax amount' do
        expect(shipping_rate.included_tax_total).to eq(shipping_rate.tax_amount)
      end
    end

    context 'with tax additional to price' do
      let(:tax_rate) do
        Spree::TaxRate.create!(
          tax_category: Spree::TaxCategory.create!(name: 'Tax Category 9'),
          name: 'Tax Rate 9',
          country_code: 'US',
          amount: 0.1
        )
      end

      before { shipping_rate.tax_rate = tax_rate }

      it 'returns 0' do
        expect(shipping_rate.included_tax_total).to eq(0)
      end
    end
  end

  context '#final_price' do
    let(:free_shipping_promotion) { create_free_shipping_promotion }
    let(:order) { shipment.order }

    it 'returns 0 if free shipping promotion is applied' do
      order.coupon_code = free_shipping_promotion.code
      Spree::PromotionHandler::Coupon.new(order).apply
      expect(order.promotions).to include(free_shipping_promotion)
      expect(shipping_rate.final_price).to eq(0.0)
    end

    it 'returns 0 if cost is lesser than the discount amount' do
      allow_any_instance_of(Spree::DeliveryRate).to receive_messages(discount_amount: -20.0)
      expect(shipping_rate.final_price).to eq(0.0)
    end

    it 'returns cost minus discount amount' do
      allow_any_instance_of(Spree::DeliveryRate).to receive_messages(discount_amount: -5.0)
      expect(shipping_rate.final_price).to eq(5.0)
    end

    it 'does not return 0 when shipment is free because of selected shipping rate' do
      shipment.shipping_rates.update_all(selected: false)
      Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 2',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: spree_fulfillments(:empty_parcel),
        shipment: shipment,
        cost: 0,
        selected: true
      )
      shipment.reload.update_amounts

      expect(shipment.free?).to eq(true)
      expect(shipping_rate.final_price).to eq(10.0)
    end
  end

  describe '#delivery_range' do
    let(:delivery_method) do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 3',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        estimated_transit_business_days_min: 1,
        estimated_transit_business_days_max: 2
      )
    end

    it 'returns the delivery range for the shipping method' do
      expect(shipping_rate.delivery_range).to eq('1-2')
    end
  end

  describe '#display_delivery_range' do
    let(:delivery_method) do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 4',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        estimated_transit_business_days_min: 1,
        estimated_transit_business_days_max: 2
      )
    end

    it 'returns the display delivery range for the shipping method' do
      expect(shipping_rate.display_delivery_range).to eq('Delivery in 1-2 business days')
    end
  end

  describe '#free?' do
    subject { shipping_rate.free? }

    context 'when the shipping rate cost is 0' do
      let(:shipping_rate) do
        Spree::DeliveryRate.create!(
          delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 5',
                                                         calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
          fulfillment: spree_fulfillments(:empty_parcel),
          cost: 0
        )
      end

      it { is_expected.to be(true) }
    end

    context 'when the shipping rate cost is not 0' do
      let(:shipping_rate) do
        Spree::DeliveryRate.create!(
          delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 6',
                                                         calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
          fulfillment: spree_fulfillments(:empty_parcel),
          cost: 10
        )
      end

      let(:shipment) { shipping_rate.shipment }
      let(:order) { shipment.order }

      it { is_expected.to be(false) }

      context 'when the shipment has a free shipping promotion' do
        let(:free_shipping_promotion) { create_free_shipping_promotion }

        before do
          order.coupon_code = free_shipping_promotion.code
          Spree::PromotionHandler::Coupon.new(order).apply
        end

        it { is_expected.to be(true) }
      end

      context 'when the discount amount is equal to the cost' do
        before do
          allow(shipping_rate).to receive(:discount_amount).and_return(-10.0)
        end

        it { is_expected.to be(true) }
      end
    end
  end

  describe 'an unpriced rate' do
    let(:rate) do
      Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 7',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: spree_fulfillments(:empty_parcel),
        cost: 0,
        unpriced: true
      )
    end

    it 'is not free — nobody has priced it yet' do
      expect(rate).not_to be_free
    end

    it 'says so on the cost and the total alike' do
      expect(rate.display_cost).to eq(I18n.t('spree.delivery_rates.quoted_after_review'))
      expect(rate.display_total).to eq(I18n.t('spree.delivery_rates.quoted_after_review'))
    end
  end

  describe 'a priced rate' do
    let(:rate) do
      Spree::DeliveryRate.create!(
        delivery_method: Spree::DeliveryMethod.create!(name: 'UPS Ground 8',
                                                       calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10)),
        fulfillment: spree_fulfillments(:empty_parcel),
        cost: 12
      )
    end

    it 'still renders its total as money, options and all' do
      expect(rate.display_total).to be_a(Spree::Money)
      expect(rate.display_total(currency: 'EUR').currency.iso_code).to eq('EUR')
    end
  end
end
