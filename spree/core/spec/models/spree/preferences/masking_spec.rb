# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Preferences::Masking do
  describe '.mask' do
    it 'returns nil for blank values' do
      expect(described_class.mask(nil)).to be_nil
      expect(described_class.mask('')).to be_nil
    end

    # One dot per hidden character, so the field reads like the credential
    # it stands for instead of a fixed stub.
    it 'masks all but the last 4 characters, keeping the hidden length' do
      expect(described_class.mask('sk_test_abcdef1234')).to eq('••••••••••••••1234')
    end

    it 'caps the dots so a long key stays readable and its exact size stays private' do
      masked = described_class.mask("EZTK#{'x' * 60}abcd")

      expect(masked).to eq("#{'•' * described_class::MAX_MASK_LENGTH}abcd")
    end

    # Showing "the last four" of a five-character value would expose most
    # of it, so short values are hidden entirely.
    it 'reveals nothing for values of 4 characters or fewer' do
      expect(described_class.mask('abc')).to eq('••••')
      expect(described_class.mask('abcd')).to eq('••••')
    end

    it 'never emits fewer dots than the round-trip guard recognizes' do
      %w[a ab abc abcd abcde].each do |value|
        expect(described_class.masked?(described_class.mask(value))).to be(true), "#{value.inspect} produced an unrecognizable mask"
      end
    end

    it 'coerces non-string values to a string before masking' do
      expect(described_class.mask(1234567890)).to eq('••••••7890')
    end
  end

  describe '.masked?' do
    it 'detects a masked string by its leading token' do
      expect(described_class.masked?('••••1234')).to be true
    end

    it 'returns false for plaintext values' do
      expect(described_class.masked?('sk_test_abcdef1234')).to be false
      expect(described_class.masked?('')).to be false
      expect(described_class.masked?(nil)).to be false
      expect(described_class.masked?(42)).to be false
    end
  end

  describe '.serialize' do
    # A throwaway payment method — keeps the test focused on the masking
    # helper instead of coupling to whichever production gateway happens to
    # expose a :password preference today. A payment method can store secrets.
    let(:preferable_class) do
      Class.new(Spree::PaymentMethod) do
        preference :api_key,        :string,   default: 'PUBLIC123'
        preference :api_secret,     :password, default: 'SECRET456'
        preference :ratio,          :decimal,  default: 0.5
        preference :enabled,        :boolean,  default: true

        def self.name
          'TestPreferable'
        end
      end
    end

    let(:preferable) { preferable_class.new }

    it 'returns {} when the receiver is nil' do
      expect(described_class.serialize(nil)).to eq({})
    end

    # Wire shape: keys are stringified so the output matches what JSON
    # consumers expect, regardless of whether the underlying preference
    # hash uses symbol or string keys internally.
    it 'returns plaintext for non-password preferences with string keys' do
      preferable.set_preference(:api_key, 'pk_live_visible')
      preferable.set_preference(:ratio, 0.25)
      preferable.set_preference(:enabled, false)

      result = described_class.serialize(preferable)

      expect(result['api_key']).to eq('pk_live_visible')
      expect(result['ratio']).to eq('0.25')
      expect(result['enabled']).to be false
    end

    it 'masks password-typed preferences' do
      preferable.set_preference(:api_secret, 'sk_live_extremely_secret_value')

      expect(described_class.serialize(preferable)['api_secret']).to eq("#{'•' * 16}alue")
    end

    context 'with money preferences' do
      let(:preferable_class) do
        Class.new(Spree::Calculator) do
          preference :amount, :money, default: 0
          preference :currency, :string, default: 'USD'

          def self.name
            'TestMoneyCalculator'
          end
        end
      end

      it "writes money to the record's currency's decimals" do
        preferable.set_preference(:amount, '12.5')

        expect(described_class.serialize(preferable)['amount']).to eq('12.50')
      end

      it 'keeps an amount below a cent, as a unit price does' do
        preferable.set_preference(:amount, '0.0125')

        expect(described_class.serialize(preferable)['amount']).to eq('0.0125')
      end

      it 'writes whole yen' do
        preferable.set_preference(:currency, 'JPY')
        preferable.set_preference(:amount, '1500')

        expect(described_class.serialize(preferable)['amount']).to eq('1500')
      end
    end

    it 'returns nil for unset password preferences (no default leakage)' do
      preferable.preferences.delete(:api_secret)

      result = described_class.serialize(preferable)

      expect(result.fetch('api_secret')).to be_nil
      # Sanity check: the unmasked default would have leaked here.
      expect(result.fetch('api_secret')).not_to eq('SECRET456')
    end

    it 'returns amounts stored as numbers before preferences were typed as exact strings' do
      calculator = Spree::Calculator::Shipping::FlatRate.new
      calculator.preferences = calculator.preferences.merge('amounts' => { 'EUR' => 12.5 }, 'amount' => 3)

      result = described_class.serialize(calculator)

      expect(result['amounts']).to eq('EUR' => '12.50')
      expect(result['amount']).to eq('3.00')
    end

    it 'returns an id list as prefixed ids, the form a write accepts' do
      channel = Spree::Channel.create!(name: 'Channel 1', code: 'channel-1')
      rule = Spree::PriceRules::ChannelRule.new(price_list: Spree::PriceList.create!(name: 'Price List 1'))
      rule.preferred_channel_ids = [channel.prefixed_id]

      expect(rule.preferences[:channel_ids]).to eq([channel.id.to_s])
      expect(described_class.serialize(rule)['channel_ids']).to eq([channel.prefixed_id])
    end
  end
end
