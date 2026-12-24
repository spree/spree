require 'spec_helper'

RSpec.describe Spree::Seeds::AllowedOrigins do
  subject { described_class.call }

  let(:store) { @default_store }

  before { allow(Rails.env).to receive(:development?).and_return(true) }

  it 'creates a localhost allowed origin' do
    expect { subject }.to change(Spree::AllowedOrigin, :count).by(1)

    origin = store.allowed_origins.last
    expect(origin.origin).to eq('http://localhost')
  end

  context 'when the allowed origin already exists' do
    before do
      Spree::AllowedOrigin.create!(store: store, origin: 'http://localhost')
    end

    it 'does not create a duplicate' do
      expect { subject }.not_to change(Spree::AllowedOrigin, :count)
    end
  end

  context 'outside development' do
    before { allow(Rails.env).to receive(:development?).and_return(false) }

    it 'allows no origin' do
      expect { subject }.not_to change(Spree::AllowedOrigin, :count)
    end
  end

  context 'when no default store exists' do
    before do
      Spree::Store.destroy_all
    end

    it 'does not raise an error' do
      expect { subject }.not_to raise_error
    end
  end
end
