# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::JobSecret do
  def through_the_queue(argument)
    ActiveJob::Arguments.deserialize(JSON.parse(ActiveJob::Arguments.serialize([argument]).to_json)).first
  end

  describe '.encrypt' do
    it 'keeps the value out of the serialized job arguments' do
      envelope = described_class.encrypt('live-token')

      expect(ActiveJob::Arguments.serialize([envelope]).to_json).not_to include('live-token')
      expect(envelope.inspect).not_to include('live-token')
    end

    it 'returns nil when there is nothing to encrypt' do
      expect(described_class.encrypt(nil)).to be_nil
      expect(described_class.encrypt({})).to be_nil
    end

    it 'leaves an envelope as it is' do
      envelope = described_class.encrypt('live-token')

      expect(described_class.encrypt(envelope)).to be(envelope)
    end
  end

  describe '.decrypt' do
    it 'reads a value back after a round trip through the queue' do
      envelope = through_the_queue(described_class.encrypt('data.reset_token' => 'live-token'))

      expect(described_class.decrypt(envelope)).to eq('data.reset_token' => 'live-token')
    end

    it 'reads an envelope whose keys were symbolized' do
      envelope = described_class.encrypt('live-token').deep_symbolize_keys

      expect(described_class.decrypt(envelope)).to eq('live-token')
    end

    it 'returns a value that was never encrypted as it is' do
      expect(described_class.decrypt('legacy-token')).to eq('legacy-token')
      expect(described_class.decrypt('data.reset_token' => 'legacy-token')).to eq('data.reset_token' => 'legacy-token')
      expect(described_class.decrypt(nil)).to be_nil
    end

    it 'returns nil and reports an envelope that does not open' do
      envelope = described_class.encrypt('live-token')
      envelope[described_class::ENVELOPE_KEY] = envelope[described_class::ENVELOPE_KEY].reverse

      expect(Rails.error).to receive(:report).with(ActiveSupport::MessageEncryptor::InvalidMessage, hash_including(source: 'spree.job_secret'))
      expect(described_class.decrypt(envelope)).to be_nil
    end
  end
end
