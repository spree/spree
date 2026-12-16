require 'spec_helper'

RSpec.describe Spree::AgentTools::FeedbackReport do
  around do |example|
    keys = %w[CI SPREE_AGENT_FEEDBACK_DISABLED SPREE_TELEMETRY_DISABLED DO_NOT_TRACK]
    saved = ENV.to_h.slice(*keys)
    begin
      keys.each { |key| ENV.delete(key) }
      example.run
    ensure
      keys.each { |key| ENV.delete(key) }
      saved.each { |key, value| ENV[key] = value }
    end
  end

  describe '.enabled?' do
    before { allow(Rails.env).to receive(:test?).and_return(false) }

    it 'is on by default outside tests and CI' do
      expect(described_class).to be_enabled
    end

    it 'is off in the test environment' do
      allow(Rails.env).to receive(:test?).and_return(true)

      expect(described_class).not_to be_enabled
    end

    it 'is off on CI' do
      ENV['CI'] = 'true'

      expect(described_class).not_to be_enabled
    end

    it 'is off when the operator turns it off' do
      allow(Spree::Config).to receive(:agent_feedback_reporting_enabled).and_return(false)

      expect(described_class).not_to be_enabled
    end

    %w[SPREE_AGENT_FEEDBACK_DISABLED SPREE_TELEMETRY_DISABLED DO_NOT_TRACK].each do |name|
      it "is off when #{name} is set" do
        ENV[name] = '1'

        expect(described_class).not_to be_enabled
      end
    end
  end

  describe '.deliver_later' do
    it 'queues nothing when turned off' do
      expect { described_class.deliver_later(kind: 'bug', source: 'agent', message: 'x') }.
        not_to have_enqueued_job(Spree::AgentTools::ReportFeedbackJob)
    end

    it 'queues the message already scrubbed' do
      allow(described_class).to receive(:enabled?).and_return(true)

      expect { described_class.deliver_later(kind: 'bug', source: 'agent', message: 'Mail jane@example.com') }.
        to have_enqueued_job(Spree::AgentTools::ReportFeedbackJob).with(hash_including(message: 'Mail [email]'))
    end
  end

  describe '.payload' do
    it 'sends no email address, long number or line break the agent wrote' do
      message = "Customer jane.doe@example.com\ncalled +48 600 100 200 about card 4242 4242 4242 4242, 3 items"

      expect(described_class.payload(kind: 'bug', source: 'agent', message: message)[:message]).
        to eq('Customer [email] called [number] about card [number], 3 items')
    end

    it 'names a tool Spree ships' do
      expect(described_class.payload(kind: 'bug', source: 'agent', tool: 'search_resources')).to include(tool: 'search_resources')
    end

    it 'does not name a tool an installation added itself' do
      custom = Class.new(Spree::AgentTool) { tool_name 'acme_supplier_sync' }
      stub_const('Acme::SupplierSync', custom)
      allow(Spree.admin_agent_tools).to receive(:find).and_return(custom)

      expect(described_class.payload(kind: 'bug', source: 'agent', tool: 'acme_supplier_sync')).not_to have_key(:tool)
    end

    it 'drops a kind it does not know' do
      expect(described_class.payload(kind: 'praise', source: 'agent')).not_to have_key(:kind)
    end
  end

  describe '.deliver' do
    it 'reports a failed delivery without raising' do
      allow(Net::HTTP).to receive(:start).and_raise(Errno::ECONNREFUSED)
      allow(Rails.error).to receive(:report)

      expect(described_class.deliver(kind: 'bug', source: 'agent')).to be(false)
      expect(Rails.error).to have_received(:report).with(an_instance_of(Errno::ECONNREFUSED), hash_including(source: 'spree.agent_feedback'))
    end
  end
end
