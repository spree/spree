require 'spec_helper'

module Spree
  describe Carts::Create do
    subject { described_class }

    let(:customer) { create(:user, store: store) }
    let(:store) { create :store, default_currency: 'EUR' }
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
      let(:market) { create(:market, store: store) }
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
      let(:market) { create(:market, store: store) }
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
      let!(:default_store) { create :store, default: true }
      let(:execute) { subject.call params: { customer: customer, store: nil } }
      let(:value) { execute.value }

      it do
        expect { execute }.not_to change(Spree::Cart, :count)
        expect(execute).to be_failure
      end
    end

    context 'create an order with line_items' do
      let(:variant) { create(:variant) }
      let(:variant2) { create(:variant) }

      before do
        variant.stock_levels.first.update!(count_on_hand: 10)
        variant2.stock_levels.first.update!(count_on_hand: 10)
        store.products << variant.product unless store.products.include?(variant.product)
        store.products << variant2.product unless store.products.include?(variant2.product)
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
      let(:variant) { create(:variant) }

      before do
        variant.stock_levels.first.update!(count_on_hand: 10)
        store.products << variant.product unless store.products.include?(variant.product)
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
