require 'spec_helper'

RSpec.describe Spree::AgentTools::CallLog do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:context) { Spree::AgentTools::Context.new(store: store, user: admin, granted_scopes: %w[read_products]) }
  let(:cache) { ActiveSupport::Cache::MemoryStore.new }
  let(:call_log) { described_class.new(context, surface: 'mcp', client: 'Claude', conversation: 'chat-1') }
  let(:stuck_after) { described_class::STUCK_AFTER }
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
    allow(Rails).to receive(:cache).and_return(cache)
    allow(Rails.error).to receive(:report)
    allow(Spree::AgentTools::FeedbackReport).to receive(:deliver_later)
  end

  def record(outcome, tool: 'get_resource', log: call_log)
    log.record(tool: tool, intent: 'Find the shaver', outcome: outcome, duration: 0.01,
               error_type: outcome == 'error' ? 'internal_error' : nil)
  end

  def stuck_reports
    have_received(:report).with(an_instance_of(Spree::AgentTools::AgentStuck), anything)
  end

  it 'names the caller with prefixed ids, never raw ones' do
    record('ok')

    expect(events.sole[:payload]).to include(store_id: store.prefixed_id, principal_id: admin.prefixed_id, client: 'Claude')
  end

  # A tool puts a reference it could not resolve, such as an email, into the
  # path, and the error tracker is a third party.
  it 'reports a server error with only the route and prefixed ids of its path' do
    failure = { method: 'GET', path: '/api/v3/admin/customers/jane%40example.com/addresses/addr_86Rf07xd4z', status: 500 }
    call_log.record(tool: 'get_resource', intent: nil, outcome: 'refused', duration: 0.01, seen: { dispatches: [failure] })

    expect(Rails.error).to have_received(:report).with(
      an_instance_of(Spree::AgentTools::DispatchFailed),
      hash_including(context: hash_including(dispatch: hash_including(path: '/api/v3/admin/customers/:value/addresses/addr_86Rf07xd4z')))
    )
  end

  # A shopper's word in the path, such as a slug, looks like a route word;
  # the route that answered tells them apart.
  it 'reports the pattern of the route that answered when it is known' do
    failure = { method: 'GET', path: '/api/v3/store/products/linen', route: '/api/v3/store/products/:id', status: 500 }
    call_log.record(tool: 'get_product', intent: nil, outcome: 'refused', duration: 0.01, seen: { dispatches: [failure] })

    expect(Rails.error).to have_received(:report).with(
      an_instance_of(Spree::AgentTools::DispatchFailed),
      hash_including(context: hash_including(dispatch: hash_including(path: '/api/v3/store/products/:id')))
    )
  end

  describe '#watch' do
    def dispatch(status, **details)
      ActiveSupport::Notifications.instrument('dispatch.spree_agent_tools', method: 'GET', path: '/api/v3/admin/products') do |payload|
        payload.merge!(status: status, **details)
      end
    end

    it 'collects the failed requests of its own call' do
      _, seen = call_log.watch { dispatch(200) && dispatch(422, error_code: 'validation_error') && dispatch(500) }

      expect(seen[:dispatches]).to contain_exactly(hash_including(status: 422, error_code: 'validation_error'),
                                                   hash_including(status: 500, path: '/api/v3/admin/products'))
    end

    it 'collects what a refusal offered' do
      _, seen = call_log.watch do
        ActiveSupport::Notifications.instrument('refusal.spree_agent_tools', offered: %w[filterable_fields])
      end

      expect(seen[:refusal]).to eq(%w[filterable_fields])
    end

    it 'leaves out a failed request of a call running in another thread' do
      _, seen = call_log.watch { Thread.new { dispatch(500) }.join }

      expect(seen[:dispatches]).to be_empty
    end
  end

  describe '#last_failure' do
    before { allow(Spree::AgentTools::ResourceMap).to receive(:find).and_call_original }

    def refuse_search(arguments)
      entry = double(filterable_fields: %w[status], filterable_scopes: %w[in_stock], writable_attribute_names: %w[name])
      allow(Spree::AgentTools::ResourceMap).to receive(:find).and_call_original
      allow(Spree::AgentTools::ResourceMap).to receive(:find).with('products').and_return(entry)
      call_log.record(tool: 'search_resources', intent: nil, outcome: 'refused', duration: 0.01, arguments: arguments,
                      seen: { dispatches: [{ status: 422, error_code: 'validation_error', error_fields: %w[name jane@example.com] }],
                              refusal: %w[filterable_fields] })
    end

    it 'describes the failed call by names, never by what the agent sent' do
      refuse_search('resource' => 'products', 'filters' => { 'status_eq' => 'jane@example.com', 'in_stock' => true, 'Jane Doe' => 1,
                                                             'jane_doe_vip' => 1, 'status_jane' => 1 },
                    'sort' => '-created_at', 'made_up' => 'x', 'intent' => 'Find the shaver')

      expect(call_log.last_failure).to eq(
        tool: 'search_resources', resource: 'products', error_type: 'refused', api_status: 422,
        api_error_code: 'validation_error', api_error_fields: %w[name], refusal_offered: %w[filterable_fields],
        arguments: %w[resource filters filters.status_eq filters.in_stock sort]
      )
    end

    it 'leaves out a resource Spree does not know' do
      refuse_search('resource' => 'jane@example.com')

      expect(call_log.last_failure).not_to have_key(:resource)
    end

    it 'is kept for the conversation, after a call that succeeds' do
      refuse_search('resource' => 'products')
      record('ok')

      expect(described_class.new(context, surface: 'mcp', conversation: 'chat-1').last_failure).to include(tool: 'search_resources')
      expect(described_class.new(context, surface: 'mcp', conversation: 'chat-2').last_failure).to be_nil
    end
  end

  describe 'the client' do
    it 'is named by the User-Agent until the client names itself' do
      log = described_class.new(context, surface: 'mcp', conversation: 'chat-1', user_agent: 'Cursor/2.1')

      expect(log.agent_client).to eq('cursor')
    end

    it 'is remembered for the conversation once the client names itself' do
      call_log.identify_client('claude-ai')

      later = described_class.new(context, surface: 'mcp', conversation: 'chat-1', user_agent: 'node')
      expect(later.agent_client).to eq('claude')
      expect(later.caller[:agent_client]).to eq('claude')
    end

    it 'is remembered by the registration when a refreshed token starts a new conversation' do
      described_class.new(context, surface: 'mcp', oauth_application_id: 'app_1', conversation: 'token:41').
        identify_client('claude-ai')

      later = described_class.new(context, surface: 'mcp', oauth_application_id: 'app_1', conversation: 'token:42')
      expect(later.agent_client).to eq('claude')
    end

    it 'is remembered even when the User-Agent already named it' do
      described_class.new(context, surface: 'mcp', conversation: 'chat-1', user_agent: 'Cursor/2.1').identify_client('cursor')

      expect(described_class.new(context, surface: 'mcp', conversation: 'chat-1', user_agent: 'node').agent_client).to eq('cursor')
    end

    it 'reads nothing when the cache fails' do
      allow(Rails.cache).to receive(:read).and_raise(StandardError)

      expect(described_class.new(context, surface: 'mcp', conversation: 'chat-1', user_agent: 'Cursor/2.1').agent_client).
        to eq('cursor')
    end

    it 'is other when the name is not a client Spree knows' do
      call_log.identify_client('Jane Doe Store Bot')

      expect(call_log.agent_client).to eq('other')
    end
  end

  describe 'stuck detection' do
    it 'reports an agent whose calls keep failing, once per run' do
      (stuck_after + 3).times { record('error') }

      expect(Rails.error).to have_received(:report).with(
        an_instance_of(Spree::AgentTools::AgentStuck),
        hash_including(severity: :warning, source: 'spree.agent_tools',
                       context: hash_including(tool: 'get_resource', error_type: 'internal_error'))
      ).once
      expect(events.count { |event| event[:name] == 'spree.agent_tools.agent_stuck' }).to eq(1)
      expect(Spree::AgentTools::FeedbackReport).to have_received(:deliver_later).with(
        hash_including(kind: 'stuck', source: 'detected', tool: 'get_resource',
                       details: hash_including(error_type: 'internal_error', failures: stuck_after))
      )
    end

    # The intent may name a customer, and the error tracker is a third party.
    it 'keeps the intent out of the error report' do
      stuck_after.times { record('error') }

      expect(Rails.error).to have_received(:report).with(
        an_instance_of(Spree::AgentTools::AgentStuck), hash_including(context: hash_excluding(:intent))
      )
    end

    it 'starts over after a call succeeds' do
      (stuck_after - 1).times { record('error') }
      record('ok')
      (stuck_after - 1).times { record('error') }

      expect(Rails.error).not_to stuck_reports
    end

    # Reading a refusal and correcting is how an agent learns the tools.
    it 'does not count the first refusal from each tool' do
      %w[get_resource search_resources describe_resource query_report curate_products set_stock].each do |tool|
        record('refused', tool: tool)
      end

      expect(Rails.error).not_to stuck_reports
    end

    it 'counts a tool that keeps refusing' do
      (stuck_after + 1).times { record('refused') }

      expect(Rails.error).to stuck_reports.once
    end

    it 'counts each conversation on its own' do
      other = described_class.new(context, surface: 'mcp', client: 'Claude', conversation: 'chat-2')

      (stuck_after - 1).times do
        record('error')
        record('error', log: other)
      end

      expect(Rails.error).not_to stuck_reports
    end

    it 'reports a run once when its calls fail at the same time' do
      threads = Array.new(stuck_after * 2) { Thread.new { record('error') } }
      threads.each(&:join)

      expect(Rails.error).to stuck_reports.once
    end

    it 'reports nothing, and says so once, when the cache keeps nothing' do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::NullStore.new)
      described_class.instance_variable_set(:@warned, nil)
      allow(Rails.logger).to receive(:warn)

      (stuck_after * 2).times { record('error') }

      expect(Rails.error).not_to stuck_reports
      expect(Rails.logger).to have_received(:warn).with(/stuck detection is off/).once
    ensure
      described_class.instance_variable_set(:@warned, nil)
    end
  end

  it 'never raises when recording fails' do
    allow(Rails.event).to receive(:notify).and_raise(RuntimeError, 'subscriber broke')

    expect { record('ok') }.not_to raise_error
    expect(Rails.error).to have_received(:report).with(an_instance_of(RuntimeError), hash_including(source: 'spree.agent_tools'))
  end
end
