require 'spec_helper'

# What an MCP request leaves behind for the people running the store, driven
# through the server the way a client reaches it. Stuck detection itself is
# covered with Spree::AgentTools::CallLog in spree_core.
RSpec.describe Spree::Mcp::Observability do
  let(:store) { @default_store }
  let(:api_key) do
    Spree::ApiKey.create!(
      name: 'API key 1',
      server_side: false,
      key_type: 'secret',
      store: store,
      scopes: ['read_all']
    )
  end
  let(:context) { Spree::AgentTools::Context.new(store: store, api_key: api_key) }
  let(:client) { store.oauth_applications.create!(name: 'Claude', redirect_uri: 'https://example.test/callback') }
  let(:server) { Spree::Mcp::Server.for(context, client: client, conversation: 'session-1', request_id: 'req-1') }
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
    allow(Rails.error).to receive(:report).and_call_original
  end

  def rpc(method, params = nil)
    message = { jsonrpc: '2.0', id: 1, method: method }
    message[:params] = params if params
    JSON.parse(server.handle_json(message.to_json))
  end

  def call_tool(name, arguments = {})
    rpc('tools/call', name: name, arguments: arguments)
  end

  def emitted(name)
    events.select { |event| event[:name] == name }
  end

  describe 'a tool call' do
    it 'is recorded with the intent the agent gave and who called' do
      call_tool('describe_reporting', 'intent' => "See which revenue\nmetrics exist")

      payload = emitted('spree.agent_tools.tool_call').sole[:payload]
      expect(payload).to include(tool: 'describe_reporting', intent: 'See which revenue metrics exist', outcome: 'ok',
                                 surface: 'mcp', store_id: store.prefixed_id, principal_id: api_key.prefixed_id,
                                 client: 'Claude', oauth_application_id: client.prefixed_id, request_id: 'req-1')
      expect(payload[:conversation]).to match(/\A\h{16}\z/)
      expect(payload[:duration_ms]).to be_a(Float)
    end

    it 'is recorded as refused when the tool refuses' do
      call_tool('get_resource', 'resource' => 'products', 'id' => 'prod_missing')

      expect(emitted('spree.agent_tools.tool_call').sole[:payload]).to include(outcome: 'refused')
    end

    it 'keeps what failed, by names, for feedback the agent sends next' do
      call_tool('get_resource', 'resource' => 'products', 'id' => 'prod_missing', 'intent' => 'Read jane@example.com')

      expect(context.call_log.last_failure).to include(
        tool: 'get_resource', resource: 'products', error_type: 'refused', api_status: 401,
        api_error_code: 'authentication_required', arguments: %w[resource id]
      )
      expect(context.call_log.last_failure.to_s).not_to include('prod_missing', 'jane')
    end

    it 'names the client by the name it gave when the conversation started' do
      rpc('initialize', protocolVersion: '2025-06-18', capabilities: {}, clientInfo: { name: 'claude-ai', version: '1.0' })
      later = Spree::Mcp::Server.for(context, client: client, conversation: 'session-1', request_id: 'req-2')

      later.handle_json({ jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: 'describe_reporting', arguments: {} } }.to_json)

      expect(emitted('spree.agent_tools.tool_call').last[:payload]).to include(agent_client: 'claude', client: 'Claude')
    end

    it 'is recorded as an error, with its reason, when the tool does not exist' do
      call_tool('no_such_tool')

      expect(emitted('spree.agent_tools.tool_call').sole[:payload]).to include(outcome: 'error', error_type: 'invalid_params')
    end

    it 'is announced as a notification, for tracing' do
      notifications = []
      callback = ->(*, payload) { notifications << payload.dup }

      ActiveSupport::Notifications.subscribed(callback, 'request.spree_mcp') { call_tool('describe_reporting') }

      expect(notifications.sole).to include(method: 'tools/call', tool: 'describe_reporting', outcome: 'ok', client: 'Claude')
    end
  end

  it 'records a request that is not a tool call' do
    rpc('tools/list')

    expect(emitted('spree.mcp.request').sole[:payload]).to include(method: 'tools/list', outcome: 'ok', client: 'Claude')
    expect(emitted('spree.agent_tools.tool_call')).to be_empty
  end

  describe 'errors' do
    it 'reports an exception a tool raises as an error' do
      allow_any_instance_of(Spree::AgentTools::DescribeReporting).to receive(:call).and_raise(RuntimeError, 'boom')

      response = call_tool('describe_reporting')

      expect(response['error']).to be_present
      expect(Rails.error).to have_received(:report).with(
        an_instance_of(RuntimeError),
        hash_including(handled: true, severity: :error, source: 'spree.mcp',
                       context: hash_including(tool: 'describe_reporting', mcp_method: 'tools/call', client: 'Claude'))
      )
    end

    # An ArgumentError used to be taken for the model filling the schema in
    # wrongly, whatever raised it, so a bug inside a tool read as a refusal.
    it 'reports an ArgumentError raised inside a tool rather than calling it a refusal' do
      allow_any_instance_of(Spree::AgentTools::DescribeReporting).to receive(:call).and_raise(ArgumentError, 'bad date')

      response = call_tool('describe_reporting')

      expect(response['error']).to be_present
      expect(Rails.error).to have_received(:report).with(an_instance_of(ArgumentError), hash_including(source: 'spree.mcp'))
    end

    # A name the client got wrong is the client's to correct, not a fault to
    # page anyone about.
    it 'does not report a call to a tool that does not exist' do
      call_tool('no_such_tool')

      expect(Rails.error).not_to have_received(:report).with(anything, hash_including(source: 'spree.mcp'))
    end

    # The name is whatever the client sent, of any length or type.
    it 'records a call to a tool that does not exist without its name' do
      call_tool('refund jane@example.com')

      expect(emitted('spree.agent_tools.tool_call').sole[:payload]).to include(outcome: 'error')
      expect(emitted('spree.agent_tools.tool_call').sole[:payload]).not_to have_key(:tool)
    end

    # A tool turns the Admin API's 500 into a refusal, which on its own looks
    # like the agent's mistake.
    it 'reports a server error behind a refusal, and records the call as an error' do
      allow_any_instance_of(Spree::AgentTools::DescribeReporting).to receive(:call) do
        ActiveSupport::Notifications.instrument('dispatch.spree_agent_tools', method: 'GET', path: '/api/v3/admin/reports') do |payload|
          payload.merge!(status: 500, request_id: 'inner-1')
        end
        { error: 'The request failed (500).' }
      end

      call_tool('describe_reporting')

      expect(emitted('spree.agent_tools.tool_call').sole[:payload]).to include(outcome: 'error', error_type: 'server_error')
      expect(Rails.error).to have_received(:report).with(
        an_instance_of(Spree::AgentTools::DispatchFailed),
        hash_including(severity: :error, context: hash_including(tool: 'describe_reporting',
                                                                 dispatch: hash_including(status: 500, request_id: 'inner-1')))
      )
    end

    # Recording runs after the tool has done its work; a write that already
    # happened must not be answered as a failure the agent then retries.
    it 'never turns a successful call into an error when recording fails' do
      allow(Spree::AgentTools::Intent).to receive(:read).and_raise(RuntimeError, 'recording broke')

      response = call_tool('describe_reporting')

      expect(response.dig('result', 'isError')).to be(false)
      expect(Rails.error).to have_received(:report).with(an_instance_of(RuntimeError), hash_including(handled: true))
    end
  end
end
