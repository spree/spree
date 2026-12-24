require 'spec_helper'

module Spree
  describe Carts::Create do
    use_record_fixtures :catalog

    subject { described_class }

    let(:customer) do
      Spree.customer_class.create!(
        email: 'customer1@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        store: store
      )
    end
    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 1',
        code: 'other-1',
        url: 'other1.example.com',
        mail_from_address: 'no-reply@example.com',
        supported_currencies: 'USD,EUR,GBP',
        default_currency: 'EUR'
      )
    end
    let(:currency) { 'USD' }
    let(:metadata) { { prop1: 2 } }
    let(:expected) { Spree::Cart.first }

    context 'create an order' do
      let(:execute) { subject.call params: { customer: customer, store: store, currency: currency, metadata: metadata } }
      let(:value) { execute.value }

      it do
        expect { execute }.to change(Spree::Cart, :count)
        expect(execute).to be_success
        expect(value).to eq expected
        expect(expected.token).to be_present
      end

      it 'applies the remaining params through the configured carts update service' do
        custom_service = Class.new(Spree::Carts::Update)
        allow(Spree).to receive(:carts_update_service).and_return(custom_service)
        expect(custom_service).to receive(:call).and_call_original

        expect(execute).to be_success
      end
    end

    context 'create an order with store currency' do
      let(:execute) { subject.call params: { customer: customer, store: store } }
      let(:value) { execute.value }

      it do
        expect { execute }.to change(Spree::Cart, :count)
        expect(execute).to be_success
        expect(value).to eq expected
        expect(expected.customer).to eq customer
        expect(expected.store).to eq store
        expect(expected.currency).to eq 'EUR'
        expect(expected.token).to be_present
      end
    end

    context 'create an order with locale' do
      let(:execute) { subject.call params: { customer: customer, store: store, currency: currency, locale: 'fr' } }
      let(:value) { execute.value }

      before do
        allow(store).to receive(:supported_locales_list).and_return(['en', 'fr'])
      end

      it do
        expect { execute }.to change(Spree::Cart, :count)
        expect(execute).to be_success
        expect(value.locale).to eq('fr')
      end
    end

    context 'create an order with default locale from Spree::Current' do
      let(:execute) { subject.call params: { customer: customer, store: store, currency: currency } }
      let(:value) { execute.value }

      before do
        allow(Spree::Current).to receive(:locale).and_return('en')
      end

      it do
        expect { execute }.to change(Spree::Cart, :count)
        expect(execute).to be_success
        expect(value.locale).to eq('en')
      end
    end

    context 'create an order with market from Spree::Current' do
      let(:market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('FR')],
          name: 'Market 1',
          currency: 'USD',
          default_locale: 'en',
          store: store
        )
      end
      let(:execute) { subject.call params: { customer: customer, store: store, currency: currency } }
      let(:value) { execute.value }

      before do
        allow(Spree::Current).to receive(:market).and_return(market)
      end

      it 'sets the market from Spree::Current' do
        expect(execute).to be_success
        expect(value.market).to eq(market)
      end
    end

    context 'create an order with explicit market' do
      let(:market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('DE')],
          name: 'Market 2',
          currency: 'USD',
          default_locale: 'en',
          store: store
        )
      end
      let(:execute) { subject.call params: { customer: customer, store: store, currency: currency, market: market } }
      let(:value) { execute.value }

      it 'uses the explicit market' do
        expect(execute).to be_success
        expect(value.market).to eq(market)
      end
    end

    context 'with the legacy user param' do
      it 'assigns the customer with a deprecation warning' do
        expect(Spree::Deprecation).to receive(:warn).with(/Pass customer: instead/)

        result = subject.call(params: { user: customer, store: store })

        expect(result).to be_success
        expect(result.value.customer).to eq customer
      end
    end

    context 'returns failure when no store is passed' do
      let!(:default_store) do
        Spree::Store.create!(
          name: 'Other Store 2',
          code: 'other-2',
          url: 'other2.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: true
        )
      end
      let(:execute) { subject.call params: { customer: customer, store: nil } }
      let(:value) { execute.value }

      it do
        expect { execute }.not_to change(Spree::Cart, :count)
        expect(execute).to be_failure
      end
    end

    context 'create an order with line_items' do
      let(:variant) { spree_variants(:large_mug) }
      let(:variant2) { spree_variants(:large_hoodie) }

      before do
        variant.stock_levels.first.update!(count_on_hand: 10)
        variant2.stock_levels.first.update!(count_on_hand: 10)
        variant.product.update!(store: store, tax_category: nil)
        variant2.product.update!(store: store, tax_category: nil)
      end

      let(:items) do
        [
          { variant_id: variant.prefixed_id, quantity: 1 },
          { variant_id: variant2.prefixed_id, quantity: 2 }
        ]
      end

      let(:execute) { subject.call params: { customer: customer, store: store, currency: currency, items: items } }
      let(:value) { execute.value }

      it 'creates order with line items' do
        expect(execute).to be_success
        expect(value.line_items.count).to eq(2)
        expect(value.line_items.find_by(variant: variant).quantity).to eq(1)
        expect(value.line_items.find_by(variant: variant2).quantity).to eq(2)
      end
    end

    context 'create an order with line_items using default quantity' do
      let(:variant) { spree_variants(:large_mug) }

      before do
        variant.stock_levels.first.update!(count_on_hand: 10)
        variant.product.update!(store: store, tax_category: nil)
      end

      let(:items) { [{ variant_id: variant.prefixed_id }] }
      let(:execute) { subject.call params: { customer: customer, store: store, currency: currency, items: items } }

      it 'defaults quantity to 1' do
        expect(execute).to be_success
        expect(execute.value.line_items.first.quantity).to eq(1)
      end
    end
  end
end
