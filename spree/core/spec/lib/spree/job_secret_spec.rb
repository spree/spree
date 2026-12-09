# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::JobSecret do
  let(:job_class) do
    Class.new(ActiveJob::Base) do
      def self.name = 'JobSecretSpecJob'

      def perform(*); end
    end
  end

  before { stub_const('JobSecretSpecJob', job_class) }

  def round_trip(argument)
    serialized = ActiveJob::Arguments.serialize([argument])
    [serialized, ActiveJob::Arguments.deserialize(JSON.parse(serialized.to_json)).first]
  end

  it 'keeps the value out of the serialized job arguments' do
    serialized, = round_trip(described_class.new('live-token'))

    expect(serialized.to_json).not_to include('live-token')
  end

  it 'reads the value back after a round trip through the queue' do
    _, secret = round_trip(described_class.new({ 'data.reset_token' => 'live-token', 'count' => 2 }))

    expect(secret).to be_a(described_class)
    expect(described_class.reveal(secret)).to eq('data.reset_token' => 'live-token', 'count' => 2)
  end

  it 'keeps the Active Job type of the value' do
    time = Time.zone.parse('2026-12-09 10:00:00')
    _, secret = round_trip(described_class.new({ 'at' => time, 'amount' => BigDecimal('9.99'), key: 'symbol key' }))

    expect(secret.value).to eq('at' => time, 'amount' => BigDecimal('9.99'), key: 'symbol key')
  end

  it 'stays encrypted when a job holding it is enqueued again for a retry' do
    job = job_class.new(described_class.new('live-token'))
    job = ActiveJob::Base.deserialize(JSON.parse(job.serialize.to_json))
    job.send(:deserialize_arguments_if_needed)

    expect(job.serialize['arguments'].to_json).not_to include('live-token')
    expect(described_class.reveal(job.arguments.first)).to eq('live-token')
  end

  it 'refuses a ciphertext that was tampered with' do
    serialized, = round_trip(described_class.new('live-token'))
    serialized.first['ciphertext'] = serialized.first['ciphertext'].reverse

    expect { ActiveJob::Arguments.deserialize(serialized) }.to raise_error(ActiveJob::DeserializationError)
  end

  it 'hides the value in logs and error reports' do
    secret = described_class.new('live-token')

    expect(secret.inspect).not_to include('live-token')
    expect(secret.to_s).not_to include('live-token')
    expect({ token: secret }.inspect).not_to include('live-token')
  end

  describe '.wrap' do
    it 'wraps a value' do
      expect(described_class.wrap('live-token')).to eq(described_class.new('live-token'))
    end

    it 'leaves a blank value and an already wrapped value as they are' do
      secret = described_class.new('live-token')

      expect(described_class.wrap(nil)).to be_nil
      expect(described_class.wrap({})).to eq({})
      expect(described_class.wrap(secret)).to be(secret)
    end
  end

  describe '.reveal' do
    it 'returns a value that was never wrapped as it is' do
      expect(described_class.reveal('legacy-token')).to eq('legacy-token')
    end
  end
end
