require 'spec_helper'

RSpec.describe Spree::AgentTools::SendFeedback do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:context) { Spree::AgentTools::Context.new(store: store, user: admin, granted_scopes: %w[read_products]) }
  let(:tool) { described_class.new(context) }
  let(:events) { [] }
  let(:event_subscriber) do
    Class.new do
      def initialize(events)
        @events = events
      end

      def emit(event)
        @events << event
      end
    end.new(events)
  end

  around do |example|
    Rails.event.subscribe(event_subscriber)
    example.run
  ensure
    Rails.event.unsubscribe(event_subscriber)
  end

  before do
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    allow(Rails.error).to receive(:report)
    allow(Spree::AgentTools::FeedbackReport).to receive(:deliver_later)
  end

  def feedback_events
    events.select { |event| event[:name] == 'spree.agent_tools.feedback' }
  end

  # Feedback changes nothing in the store, so any agent may send it.
  it 'is offered to every caller' do
    expect(tool).to be_permitted
    expect(tool).not_to be_mutating
  end

  it 'lists the kinds of feedback it takes' do
    expect(described_class.input_schema.dig('properties', 'kind', 'enum')).to eq(described_class::KINDS)
  end

  it 'records the feedback on one line and passes it on to the Spree team' do
    result = tool.call(kind: 'bug', message: "search_resources ignored\nmy filter", tool: 'search_resources')

    expect(result[:summary]).to be_present
    expect(feedback_events.sole[:payload]).to eq(kind: 'bug', tool: 'search_resources', message: 'search_resources ignored my filter',
                                                 store_id: store.prefixed_id, principal_id: admin.prefixed_id)
    expect(Spree::AgentTools::FeedbackReport).to have_received(:deliver_later).
      with(kind: 'bug', source: 'agent', tool: 'search_resources', message: 'search_resources ignored my filter',
           client: nil, details: {})
    expect(Rails.error).not_to have_received(:report)
  end

  describe 'about a call that just failed' do
    let!(:call_log) { Spree::AgentTools::CallLog.new(context, surface: 'mcp', conversation: 'chat-1', user_agent: 'claude-code/2.0') }

    before do
      entry = double(filterable_fields: %w[status], filterable_scopes: [], writable_attribute_names: [])
      allow(Spree::AgentTools::ResourceMap).to receive(:find).and_call_original
      allow(Spree::AgentTools::ResourceMap).to receive(:find).with('products').and_return(entry)
      call_log.record(tool: 'search_resources', intent: nil, outcome: 'refused', duration: 0.01,
                      arguments: { 'resource' => 'products', 'filters' => { 'status_eq' => 'x', 'jane_doe_vip' => 1 } },
                      seen: { refusal: %w[filterable_fields] })
    end

    it 'passes on what Spree recorded about that call, and the client' do
      tool.call(kind: 'bug', message: 'The filter was refused')

      details = { resource: 'products', error_type: 'refused', refusal_offered: %w[filterable_fields],
                  arguments: %w[resource filters filters.status_eq] }
      expect(Spree::AgentTools::FeedbackReport).to have_received(:deliver_later).
        with(hash_including(tool: 'search_resources', client: 'claude', details: details))
      expect(feedback_events.sole[:payload]).to include(tool: 'search_resources', failure: hash_including(error_type: 'refused'))
    end

    it 'leaves it out of feedback about another tool' do
      tool.call(kind: 'suggestion', message: 'Reports could group by week', tool: 'query_report')

      expect(Spree::AgentTools::FeedbackReport).to have_received(:deliver_later).with(hash_including(tool: 'query_report', details: {}))
    end
  end

  # The error tracker is a third party, and the message may name a customer.
  it 'reports an agent that says it is stuck, without its message' do
    tool.call(kind: 'stuck', message: 'jane@example.com cannot be refunded', tool: 'search_resources')

    expect(Rails.error).to have_received(:report).with(
      an_instance_of(Spree::AgentTools::AgentStuck),
      hash_including(handled: true, severity: :warning, source: 'spree.agent_tools',
                     context: { kind: 'stuck', tool: 'search_resources', store_id: store.prefixed_id, principal_id: admin.prefixed_id })
    )
  end

  # `tool` is free text from the agent too, so only a real tool's name is
  # reported, and never in the error's text.
  it 'leaves out a tool name that names no tool' do
    tool.call(kind: 'stuck', message: 'Cannot refund', tool: 'refund for jane@example.com')

    expect(Rails.error).to have_received(:report).with(
      having_attributes(message: 'Agent reported it is stuck'),
      hash_including(context: { kind: 'stuck', store_id: store.prefixed_id, principal_id: admin.prefixed_id })
    )
  end

  # An agent can be steered by what it reads, a buyer's document included,
  # into sending feedback in a loop.
  it 'stops taking feedback from one person after the hourly limit' do
    described_class::HOURLY_LIMIT.times { tool.call(kind: 'suggestion', message: 'More filters') }

    result = tool.call(kind: 'suggestion', message: 'More filters')

    expect(result[:error]).to include('already sent')
    expect(feedback_events.size).to eq(described_class::HOURLY_LIMIT)
  end

  it 'refuses a kind it does not know' do
    expect(tool.call(kind: 'praise', message: 'Great tools')[:error]).to include('stuck, bug')
    expect(events).to be_empty
  end
end
