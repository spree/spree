require 'spec_helper'

RSpec.describe Spree::Api::OpenAPI::OperationIds do
  describe '.generate' do
    it 'names an operation by the path and the action' do
      expect(described_class.generate('/api/v3/store/products', 'index')).to eq('products_list')
      expect(described_class.generate('/api/v3/admin/orders/{order_id}/items/{id}', 'destroy')).to eq('orders_items_delete')
      expect(described_class.generate('/api/v3/admin/orders/{id}/cancel', 'cancel')).to eq('orders_cancel')
      expect(described_class.generate('/api/v3/oauth/protected-resource/{resource_key}', 'show')).to eq('oauth_protected_resource_get')
    end
  end

  describe '.fill!' do
    def document(operations)
      { paths: { '/api/v3/admin/orders/{id}' => operations } }
    end

    it 'gives an operation with no id one, right after its summary' do
      doc = document(get: { summary: 'Get an order', tags: ['Orders'] })

      described_class.fill!(doc)

      expect(doc[:paths]['/api/v3/admin/orders/{id}'][:get].to_a).
        to eq([[:summary, 'Get an order'], [:operationId, 'orders_get'], [:tags, ['Orders']]])
    end

    it 'keeps an id the spec declares' do
      doc = document(get: { summary: 'Get an order', operationId: 'orders_fetch' })

      described_class.fill!(doc)

      expect(doc[:paths]['/api/v3/admin/orders/{id}'][:get][:operationId]).to eq('orders_fetch')
    end

    it 'refuses a declared id that is the generated one, which would no longer name an agent tool' do
      expect { described_class.fill!(document(get: { summary: 'Get an order', operationId: 'orders_get' })) }.
        to raise_error(/also its generated one/)
    end

    it 'refuses two operations with one id' do
      doc = document(get: { summary: 'Get an order' }, patch: { summary: 'Update an order', operationId: 'orders_get_twice' })
      doc[:paths]['/api/v3/admin/orders/{id}/cancel'] = { patch: { summary: 'Cancel', operationId: 'orders_get_twice' } }

      expect { described_class.fill!(doc) }.to raise_error(/share the operationId orders_get_twice/)
    end
  end

  # The checked-in API reference, as code generators and agents read it.
  %w[store admin seller].each do |api|
    it "gives every #{api} operation a distinct operationId" do
      document = YAML.load_file(Rails.root.join("../../../../docs/api-reference/#{api}.yaml"))
      ids = document['paths'].flat_map do |path, operations|
        operations.slice(*described_class::HTTP_VERBS).map { |verb, operation| [operation['operationId'], "#{verb.upcase} #{path}"] }
      end

      expect(ids.select { |id, _operation| id.blank? }.map(&:last)).to be_empty, 'regenerate the API reference'
      expect(ids.map(&:first).tally.select { |_id, count| count > 1 }.keys).to be_empty
    end
  end

  # A generated id is what every operation in core's document carries; only
  # one a spec declares names an agent tool or makes a create a tool.
  describe 'agent tools' do
    let(:operations) { Spree::Api::AgentOperations }

    def candidate(verb, path, operation_id)
      found = operations.candidates.find { |candidate| candidate[:verb] == verb && candidate[:path] == path }
      found.deep_dup.tap { |candidate| candidate[:operation]['operationId'] = operation_id }
    end

    it 'names a tool by its resource and action when the id is generated' do
      receive = candidate('patch', '/api/v3/admin/orders/{order_id}/returns/{id}/receive', 'orders_returns_receive')

      expect(operations.tool_name(receive)).to eq('returns_receive')
    end

    it 'leaves a create with a generated id to the generic tools' do
      create = candidate('post', '/api/v3/admin/orders/{order_id}/items', 'orders_items_create')

      expect(operations.disposition(create)).to eq(:crud)
    end

    it 'names a tool by an id the spec declares' do
      create = candidate('post', '/api/v3/admin/orders/{order_id}/items', 'orders_add_item')

      expect(operations.disposition(create)).to eq(:included)
      expect(operations.tool_name(create)).to eq('orders_add_item')
    end
  end
end
