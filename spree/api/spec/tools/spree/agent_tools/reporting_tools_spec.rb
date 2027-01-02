require 'spec_helper'

# The reporting tools run the same queries the dashboard charts run, against
# the same semantic registry, so an agent and a chart cannot disagree about
# what a number means. What matters here is that the tools reach the registry,
# stay compact, and refuse a member the caller may not reference.
RSpec.describe 'agent reporting tools' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:api_key) { create_api_key(name: 'API key 1', store: store, scopes: scopes) }
  let(:scopes) { ['read_all'] }
  let(:context) { Spree::AgentTools::Context.new(store: store, api_key: api_key, request_headers: agent_headers_for_key(api_key)) }

  def tool(name)
    Spree.admin_agent_tools.available_for(context).find { |candidate| candidate.tool_name == name }
  end

  describe 'describe_reporting' do
    it 'hands the model the real metric and dimension names' do
      result = tool('describe_reporting').call

      names = result[:metrics].map { |metric| metric[:name].to_s }

      expect(names).to include('orders', 'net_sales')
      expect(result[:dimensions]).to be_present
    end

    # A member the key cannot reference must not be offered, or the model
    # composes a query it is then refused for.
    context 'with a key that cannot read products' do
      let(:scopes) { %w[read_reports read_orders] }

      it 'leaves out the members that key could not query' do
        offered = tool('describe_reporting').call[:metrics].map { |metric| metric[:name].to_s }
        every = Spree.reporting.metrics.keys.map(&:to_s)

        expect(offered).not_to match_array(every)
      end
    end
  end

  describe 'query_report' do
    # A grouped row holds a raw primary key. Handing a model
    # `{"product" => 3}` answers "which products sell best" with a number it
    # cannot read, so the key is resolved the same way the Admin API
    # resolves it.
    it 'names what a dimension grouped by' do
      product = spree_products(:shirt).tap { |product| product.update!(name: 'Rotary Shaver 9000') }
      order = spree_orders(:placed)
      order.line_items.first.update!(variant: product.default_variant)

      result = tool('query_report').call(metrics: ['units_sold'], dimensions: ['product'])

      expect(result[:error]).to be_nil
      expect(result[:rows].map { |row| row[:dimensions][:product] }).to include('Rotary Shaver 9000')
    end

    before { spree_orders(:other_placed) }

    it 'answers with totals' do
      result = tool('query_report').call(metrics: ['orders'])

      expect(result[:error]).to be_nil
      expect(result.dig(:totals, 'orders', :value) || result.dig(:totals, :orders, :value)).to be_present
    end

    it 'groups by a dimension when asked' do
      result = tool('query_report').call(metrics: ['orders'], dimensions: ['completed_at'])

      expect(result[:error]).to be_nil
      expect(result[:rows]).to be_an(Array)
    end

    # Rows land in the model's context verbatim, so a query that would return
    # thousands is capped rather than filling the window.
    it 'caps how many rows it will return' do
      result = tool('query_report').call(metrics: ['orders'], dimensions: ['completed_at'], limit: 10_000)

      expect(result[:error]).to be_nil
      expect(result[:row_count]).to be <= Spree::AgentTools::QueryReport::MAX_LIMIT
    end

    # The registry's own rejection carries the valid names, so the model can
    # correct itself instead of guessing again.
    it 'names the valid members when given one that does not exist' do
      result = tool('query_report').call(metrics: ['profit_margin_squared'])

      expect(result[:error]).to be_present
      expect(result[:valid]).to be_present
    end

    context 'with a key lacking the scope a member needs' do
      let(:scopes) { %w[read_reports read_orders] }

      it 'refuses rather than answering from data the key cannot see' do
        product_metric = Spree.reporting.metrics.values.find { |metric| metric.key_scope == 'read_products' }
        skip 'no product-scoped metric registered' if product_metric.nil?

        result = tool('query_report').call(metrics: [product_metric.name.to_s])

        expect(result[:error]).to be_present
      end
    end
  end

  describe 'what a key without read_reports is offered' do
    let(:scopes) { ['read_products'] }

    it 'is not offered the reporting tools' do
      names = Spree.admin_agent_tools.available_for(context).map(&:tool_name)

      expect(names).not_to include('query_report', 'describe_reporting')
    end
  end
  # A dimension is a permission question, and a delegated credential answers
  # it with its own scopes rather than its owner's whole role — otherwise a
  # grant for reports and orders could group by products too.
  describe 'a dimension the grant does not cover' do
    let(:staff) { spree_admin_users(:admin) }
    let(:narrow) do
      Spree::AgentTools::Context.new(
        store: store, user: staff, granted_scopes: %w[read_reports read_orders],
        request_headers: agent_headers_for(staff)
      )
    end

    it 'refuses to group by it' do
      tool = Spree.admin_agent_tools.available_for(narrow).find { |t| t.tool_name == 'query_report' }

      result = tool.call(metrics: ['gross_sales'], dimensions: ['product'])

      expect(result[:error]).to include('permission')
      expect(result[:rows]).to be_nil
    end

    it 'still allows one the grant covers' do
      tool = Spree.admin_agent_tools.available_for(narrow).find { |t| t.tool_name == 'query_report' }

      result = tool.call(metrics: ['gross_sales'], dimensions: ['completed_at'])

      expect(result[:error]).to be_nil
    end
  end

  # The reporting endpoint refuses these, so the tool must too.
  describe 'what the staff member may not read' do
    let(:staff) { spree_admin_users(:admin) }
    let(:ability) { Spree::Ability.new(staff, store: store) }
    let(:staff_context) { Spree::AgentTools::Context.new(store: store, user: staff, ability: ability) }

    def report(**arguments)
      Spree::AgentTools::QueryReport.new(staff_context).call(**arguments)
    end

    it 'refuses order figures to someone who may not read orders' do
      ability.cannot :read, Spree::Order

      result = report(metrics: ['gross_sales'])

      expect(result[:error]).to include('orders')
      expect(result[:totals]).to be_nil
    end

    it 'refuses a dimension a host app rule closes' do
      ability.cannot :read, Spree::Product

      expect(report(metrics: ['gross_sales'], dimensions: ['product'])[:error]).to include('products')
      expect(report(metrics: ['gross_sales'])[:error]).to be_nil
    end

    it 'names a subject that is not a model' do
      ability.cannot :read, :loyalty_points
      allow(Spree.reporting.dimensions[:product]).to receive(:subject).and_return(-> { :loyalty_points })

      expect(report(metrics: ['gross_sales'], dimensions: ['product'])[:error]).to include('loyalty points')
    end
  end
end
