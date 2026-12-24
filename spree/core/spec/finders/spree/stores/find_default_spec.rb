require 'spec_helper'

module Spree
  describe Stores::FindDefault do
    subject { described_class.new(scope: scope, url: url).execute }

    let!(:store) { @default_store }
    let!(:store_2) do
      Spree::Store.create!(
        name: 'Other Store 1',
        code: 'other-1',
        mail_from_address: 'no-reply@example.com',
        supported_currencies: 'USD,EUR,GBP',
        url: 'another.com',
        default_currency: 'GBP'
      )
    end

    let(:scope) { nil }
    let(:url) { nil }

    before do
      Spree::Current.store = nil
    end

    context 'no arguments' do
      it { expect(subject).to eq(store) }
      it { subject; expect(Spree::Current.store).to eq(store) }
    end

    context 'with url argument (ignored)' do
      let(:url) { 'another.com' }

      it 'returns the default store regardless of url' do
        expect(subject).to eq(store)
      end
    end

    context 'with scope' do
      let(:scope) { Spree::Store.where(default_currency: 'GBP') }

      it 'returns the first store in scope' do
        expect(subject).to eq(store_2)
      end
    end

    context 'when no default store exists' do
      before do
        Spree::Store.update_all(default: false)
      end

      it 'returns the first store' do
        expect(subject).to eq(store)
      end
    end
  end
end
