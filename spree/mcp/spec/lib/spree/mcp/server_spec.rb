require 'spec_helper'

# The protocol layer, exercised the way a client exercises it: by handing the
# server a JSON-RPC string and reading what comes back. No LLM anywhere — an
# MCP client is a JSON-RPC sender, so the whole surface is testable with
# records and strings.
RSpec.describe Spree::Mcp::Server do
  use_record_fixtures

  let(:store) { @default_store }
  let(:api_key) { create_api_key(name: 'API key 1', store: store, scopes: scopes) }
  let(:scopes) { ['read_all'] }
  # A tool that dispatches authenticates as the caller did, so a context
  # built by hand carries the credential a real request would have.
  let(:context) do
    Spree::AgentTools::Context.new(
      store: store, api_key: api_key,
      request_headers: { 'HTTP_X_SPREE_API_KEY' => api_key.plaintext_token,
                         'HTTP_HOST' => 'www.example.com' }
    )
  end
  let(:server) { described_class.for(context) }

  def call(method, **params)
    message = { jsonrpc: '2.0', id: 1, method: method }
    message[:params] = params if params.any?

    JSON.parse(server.handle_json(message.to_json))
  end

  describe 'initialize' do
    it 'answers with the store name and usage instructions' do
      result = call('initialize', protocolVersion: '2026-07-28', capabilities: {},
                                  clientInfo: { name: 'rspec', version: '1' })['result']

      expect(result.dig('serverInfo', 'name')).to eq('spree-admin')
      expect(result['instructions']).to include('describe_resource')
    end

    # Not every client asks for the templates, so the addresses of the files
    # a model may read are in the instructions it is always given.
    it 'tells the model how the files it may read are addressed' do
      instructions = call('initialize', protocolVersion: '2026-07-28', capabilities: {},
                                        clientInfo: { name: 'rspec', version: '1' }).dig('result', 'instructions')

      expect(instructions).to include('spree+invoice://', 'spree+order-document://')
    end
  end

  describe 'tools/list' do
    let(:tools) { call('tools/list').dig('result', 'tools') }
    let(:names) { tools.map { |tool| tool['name'] } }

    context 'with a read-only key' do
      let(:scopes) { ['read_all'] }

      it 'offers the read tools' do
        expect(names).to include('search_resources', 'get_resource', 'describe_resource')
      end

      it 'offers a way to send feedback, without asking for approval' do
        feedback = tools.find { |tool| tool['name'] == 'send_feedback' }

        expect(feedback.dig('annotations', 'readOnlyHint')).to be(true)
      end

      # Listed first, so a model states what it is doing before it fills in
      # the rest; optional, so a client that leaves it out still works.
      it 'asks every tool call for its intent, first and optional' do
        expect(tools).to all(satisfy { |tool| tool.dig('inputSchema', 'properties').keys.first == 'intent' })
        expect(tools.flat_map { |tool| Array(tool.dig('inputSchema', 'required')) }).not_to include('intent')
      end

      it 'offers no tool that changes store data' do
        expect(names).not_to include('create_resource', 'update_resource', 'delete_resource')
      end

      it 'does not name a workflow tool the key could not run' do
        expect(names).not_to include('orders_cancel', 'products_update')
      end

      it 'marks a search read-only, so a client need not prompt for it' do
        search = tools.find { |tool| tool['name'] == 'search_resources' }

        expect(search.dig('annotations', 'readOnlyHint')).to be(true)
        expect(search.dig('annotations', 'destructiveHint')).to be(false)
      end

      it 'marks a search as staying inside the store' do
        search = tools.find { |tool| tool['name'] == 'search_resources' }

        expect(search.dig('annotations', 'openWorldHint')).to be(false)
      end

      it 'marks a read that asks the storefront or a provider as leaving the store' do
        guide = tools.find { |tool| tool['name'] == 'agentic_shopping_show' }

        expect(guide.dig('annotations', 'readOnlyHint')).to be(true)
        expect(guide.dig('annotations', 'openWorldHint')).to be(true)
      end

      it "marks an operation that reads the store's own records as staying inside it" do
        storefront = tools.find { |tool| tool['name'] == 'storefront_show' }

        expect(storefront.dig('annotations', 'openWorldHint')).to be(false)
      end

      # An export changes nothing, but it produces a file of store data and
      # mails a link to it — that leaves the building, so it is annotated for
      # confirmation even though the key only reads.
      it 'still marks an export for confirmation, as additive and leaving the store' do
        export = tools.find { |tool| tool['name'] == 'create_export' }

        expect(export.dig('annotations', 'readOnlyHint')).to be(false)
        expect(export.dig('annotations', 'destructiveHint')).to be(false)
        expect(export.dig('annotations', 'openWorldHint')).to be(true)
      end
    end

    context 'with a key scoped to one resource' do
      let(:scopes) { ['write_products'] }

      it 'offers that resource\'s workflow tools' do
        expect(names).to include('products_activate', 'products_draft')
      end

      it 'offers no other resource\'s write tools' do
        expect(names).not_to include('orders_cancel', 'sellers_approve')
      end
    end

    context 'with a full-access key' do
      let(:scopes) { ['write_all'] }

      it 'offers the workflow tools as destructive, so clients gate them' do
        cancel = tools.find { |tool| tool['name'] == 'orders_cancel' }

        expect(cancel.dig('annotations', 'destructiveHint')).to be(true)
        expect(cancel.dig('annotations', 'readOnlyHint')).to be(false)
        expect(cancel.dig('annotations', 'openWorldHint')).to be(true)
      end

      it 'gives each tool a title people can read beside its name' do
        title = ->(name) { tools.find { |tool| tool['name'] == name }['title'] }

        expect(title.call('orders_cancel')).to eq('Cancel an order')
        expect(title.call('search_resources')).to eq('Search records')
        expect(tools).to all(include('title'))
      end

      it 'tells an upload apart from a delete' do
        upload = tools.find { |tool| tool['name'] == 'upload_file' }
        delete = tools.find { |tool| tool['name'] == 'delete_resource' }

        expect(upload.dig('annotations', 'destructiveHint')).to be(false)
        expect(delete.dig('annotations', 'destructiveHint')).to be(true)
      end

      # A create reaches every writable resource, refunds and payments
      # among them, so it is warned about like any other write.
      it 'keeps the generic create destructive' do
        create = tools.find { |tool| tool['name'] == 'create_resource' }

        expect(create.dig('annotations', 'destructiveHint')).to be(true)
      end

      it 'builds each action tool\'s schema from its Admin API operation' do
        cancel = tools.find { |tool| tool['name'] == 'orders_cancel' }
        properties = cancel.dig('inputSchema', 'properties')

        expect(properties).to include('id', 'refund_payments', 'cancel_note')
      end

      it 'never offers the principal or the store as a parameter' do
        offered = tools.flat_map { |tool| tool.dig('inputSchema', 'properties').to_h.keys }

        expect(offered).not_to include('canceler', 'store', 'store_id')
      end

      it 'hides a deprecated parameter the allowlist excludes' do
        cancel = tools.find { |tool| tool['name'] == 'orders_cancel' }

        expect(cancel.dig('inputSchema', 'properties')).not_to have_key('restock_items')
      end

      it 'gives every tool a name the protocol accepts' do
        expect(names).to all(match(/\A[a-zA-Z0-9_-]{1,64}\z/))
      end

      # A JSON Schema array without `items` is ambiguous, and the client
      # validates arguments against the schema before the tool runs — so a
      # list parameter that does not say what it holds is refused as invalid
      # arguments, whatever the caller sends.
      it 'says what every array parameter holds' do
        arrays = tools.flat_map do |tool|
          tool.dig('inputSchema', 'properties').filter_map do |name, property|
            "#{tool['name']}.#{name}" if property['type'] == 'array' && property['items'].blank?
          end
        end

        expect(arrays).to be_empty
      end
    end
  end

  describe 'tools/call' do
    let(:scopes) { ['write_all'] }

    # The bug this guards: metrics is a list of names, and an `items: object`
    # schema made every real call fail validation before reaching the tool.
    it 'accepts a list of names for a reporting query' do
      response = call('tools/call', name: 'query_report', arguments: { 'metrics' => %w[orders] })

      expect(response.dig('result', 'isError')).to be(false)
    end

    # Claude reads the text block, so a payload that travels only as
    # structured content reaches the model as nothing. This shipped the other
    # way round once: a search answered "Found 1 match." with the match
    # stripped out, and the model could not name what it had just found.
    it 'carries the records in the text, not only in structured content' do
      spree_products(:shirt).tap { |product| product.update!(name: 'Context Budget') }

      response = call('tools/call', name: 'search_resources',
                                    arguments: { 'resource' => 'products', 'filters' => { 'name_cont' => 'Context' } })
      text = response.dig('result', 'content', 0, 'text').to_s

      expect(text).to include('Context Budget')
      expect(JSON.generate(response.dig('result', 'structuredContent'))).to include('Context Budget')
    end

    # The other half of the rule. A client may render the structured half,
    # the text half, or both — the protocol does not say — so a result whose
    # whole body is the answer has to carry it in the text. Naming the keys
    # and trusting the client to look elsewhere left a model reading
    # "Returned meta, families, metrics…" where it asked for the schema.
    it 'carries the answer as text when the payload is not a record list' do
      response = call('tools/call', name: 'describe_reporting', arguments: {})
      text = response.dig('result', 'content', 0, 'text').to_s

      expect(text).to include('metrics')
      expect(JSON.parse(text)).to include('families')
    end

    # A count describes an answer rather than being one. An empty result may
    # say so in a sentence, but a result holding records has to hand them
    # over — the model cannot act on "Found 2 matches."
    it 'never reduces a page of records to a count' do
      spree_products(:shirt, :cap).each { |product| product.update!(name: "Rotary #{product.name}") }

      response = call('tools/call', name: 'search_resources',
                                    arguments: { 'resource' => 'products', 'filters' => { 'name_cont' => 'Rotary' } })
      text = response.dig('result', 'content', 0, 'text').to_s

      expect(text).not_to match(/\AFound \d+ match(es)?\.\z/)
      expect(JSON.parse(text)['records'].size).to eq(2)
    end

    it 'returns structured content from a read tool' do
      spree_products(:shirt).tap { |product| product.update!(name: 'Rotary Shaver 9000') }

      response = call('tools/call', name: 'search_resources',
                                    arguments: { 'resource' => 'products', 'filters' => { 'name_cont' => 'Rotary' } })

      expect(response.dig('result', 'isError')).to be(false)
      expect(response.dig('result', 'structuredContent', 'records').first['title']).to eq('Rotary Shaver 9000')
    end

    context 'when the caller was never offered the tool' do
      let(:scopes) { ['read_products'] }

      # A protocol-level error rather than a forbidden result: the tool was
      # never named to this caller, so as far as this server is concerned it
      # does not exist — which says nothing about what else the store has.
      it 'refuses at the protocol level rather than reporting forbidden' do
        response = call('tools/call', name: 'orders_cancel', arguments: { 'order' => 'order_abc' })

        expect(response).to have_key('error')
        expect(response['result']).to be_nil
        expect(response.to_s.downcase).not_to include('forbidden')
      end
    end

    it 'returns the tool\'s own refusal as a tool error the model can read' do
      response = call('tools/call', name: 'get_resource', arguments: { 'resource' => 'products', 'id' => 'prod_missing' })

      expect(response.dig('result', 'isError')).to be(true)
      expect(response.dig('result', 'content').first['text']).to include('prod_missing')
    end

    # A refusal carries what the model needs to correct itself — the fields
    # that can be filtered, the resources that exist. Forwarding only the
    # message left the model guessing at a list the tool had already built.
    it 'carries the correction hints a refusal computed' do
      response = call('tools/call', name: 'search_resources',
                                    arguments: { 'resource' => 'products', 'filters' => { 'notreal_eq' => 'x' } })
      text = response.dig('result', 'content').first['text']

      expect(response.dig('result', 'isError')).to be(true)
      expect(text).to include('notreal_eq')
      expect(text).to include('filterable_fields')
      expect(text).to include('name')
    end

    it 'refuses an id belonging to another store' do
      other_product = create_product(
        sku: 'PRODUCT-1',
        store: spree_stores(:other),
        name: 'Not Ours'
      )

      response = call('tools/call', name: 'get_resource', arguments: { 'resource' => 'products', 'id' => other_product.prefixed_id })

      expect(response.dig('result', 'isError')).to be(true)
    end

    # The intent is the server's to record. A tool that does not declare one
    # would refuse an unknown keyword if it were passed on.
    it 'accepts an intent on a tool that does not declare one' do
      response = call('tools/call', name: 'describe_reporting', arguments: { 'intent' => 'Check the revenue metrics' })

      expect(response.dig('result', 'isError')).to be(false)
    end

    it 'names the parameter when the arguments do not fit the schema' do
      response = call('tools/call', name: 'get_resource', arguments: { 'resource' => 'products' })

      expect(response.to_s).to include('id')
    end

    # The gem answers a crash with a generic error and hands the exception to
    # a reporter that does nothing unless set, so this once reached no one.
    it 'reports a tool that raises, without telling the client why' do
      allow_any_instance_of(Spree::AgentTools::DescribeReporting).to receive(:call).and_raise(RuntimeError, 'boom')
      allow(Rails.error).to receive(:report)

      response = call('tools/call', name: 'describe_reporting', arguments: {})

      expect(Rails.error).to have_received(:report).with(
        an_instance_of(RuntimeError),
        hash_including(source: 'spree.mcp',
                       context: hash_including(store_id: store.prefixed_id, mcp_method: 'tools/call', tool: 'describe_reporting'))
      )
      expect(response).to have_key('error')
      expect(response.to_s).not_to include('boom')
    end

    # The gem takes its validation switches from the per-server configuration
    # whether set or not, so a host's own global settings have to be carried.
    context 'when the host app configured the gem itself' do
      let(:host_reports) { [] }
      let(:host_configuration) do
        MCP::Configuration.new(
          validate_tool_call_arguments: false,
          exception_reporter: ->(exception, _details) { host_reports << exception }
        )
      end

      before { allow(MCP).to receive(:configuration).and_return(host_configuration) }

      it 'keeps its settings and its reporter' do
        allow(Rails.error).to receive(:report)

        call('tools/call', name: 'not_a_tool', arguments: {})

        expect(server.configuration.validate_tool_call_arguments).to be(false)
        expect(host_reports.size).to eq(1)
        expect(Rails.error).not_to have_received(:report)
      end
    end

    # A client can name a tool that does not exist as often as it likes.
    it 'does not report a call to a tool that does not exist' do
      allow(Rails.error).to receive(:report)

      call('tools/call', name: 'not_a_tool', arguments: {})

      expect(Rails.error).not_to have_received(:report)
    end
  end
end
