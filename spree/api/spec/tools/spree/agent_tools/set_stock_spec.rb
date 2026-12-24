require 'spec_helper'

# "Forty in stock" is the thing a merchant says that an agent could not do at
# all before: setting a count needs an endpoint, and reaching the workflow
# directly skipped the store scoping its one caller performed.
RSpec.describe 'agent stock setting' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:api_key) do
    Spree::ApiKey.create!(
      name: 'API key 1',
      server_side: false,
      key_type: 'secret',
      store: store,
      scopes: ['write_all']
    )
  end
  let(:context) do
    Spree::AgentTools::Context.new(store: store, api_key: api_key,
                                   request_headers: agent_headers_for_key(api_key))
  end
  let(:variant) { spree_products(:shirt).variants.first }
  let(:location) do
    store.stock_locations.first || Spree::StockLocation.create!(
      name: 'Location 1',
      country_code: 'US',
      state_code: 'NY',
      active: true,
      backorderable_default: true,
      propagate_all_variants: false,
      store: store
    )
  end
  let(:level) do
    Spree::StockLevel.find_or_create_by!(variant: variant, stock_location: location) do |record|
      record.count_on_hand = 5
    end
  end

  def tool(ctx = context)
    Spree.admin_agent_tools.available_for(ctx).find { |candidate| candidate.tool_name == 'set_stock' }
  end

  def row(**attributes)
    { 'variant_id' => variant.prefixed_id, 'stock_location_id' => location.prefixed_id }.merge(
      attributes.transform_keys(&:to_s)
    )
  end

  describe 'counting a shelf' do
    it 'sets it to the figure given' do
      level

      result = tool.call(rows: [row(count_on_hand: 40, reason: 'received')])

      expect(result[:error]).to be_nil
      expect(level.reload.count_on_hand).to eq(40)
    end

    it 'adjusts it by a difference' do
      level.update!(count_on_hand: 10)

      tool.call(rows: [row(adjustment: -2, reason: 'damaged')])

      expect(level.reload.count_on_hand).to eq(8)
    end

    # Stock changes are movements so a merchant can see why a figure changed.
    it 'records the change in the stock history' do
      level

      expect { tool.call(rows: [row(count_on_hand: 40, reason: 'received')]) }.
        to change { level.reload.stock_movements.count }.by(1)
    end

    it 'labels each movement with the reason given' do
      level.update!(count_on_hand: 25)

      tool.call(rows: [row(adjustment: 10, reason: 'received')])
      tool.call(rows: [row(adjustment: -1, reason: 'damaged')])

      expect(level.reload.count_on_hand).to eq(34)
      expect(level.stock_movements.order(:id).last(2).map(&:reason)).to eq(%w[Received Damaged])
    end

    it 'labels a set figure with the reason given' do
      level

      tool.call(rows: [row(count_on_hand: 40, reason: 'count')])

      expect(level.reload.stock_movements.order(:id).last.reason).to eq('Count')
    end
  end

  describe 'refusals' do
    it 'needs at least one row' do
      expect(tool.call(rows: [])[:error]).to include('at least one row')
    end

    # The endpoint names which field each row is missing, and the tool passes
    # that through — a model repairs the row it got wrong instead of resending
    # the whole batch.
    it 'names the row that is missing a variant and a location' do
      result = tool.call(rows: [{ 'count_on_hand' => 5 }])

      expect(result[:error]).to include('variant')
      expect(result[:rows].to_a.first).to include('index' => 0)
      expect(result[:rows].to_a.first['missing']).to include('variant_id', 'stock_location_id')
    end

    # The endpoint's own refusal: a count and an adjustment together is
    # ambiguous, and it says so rather than picking one.
    it 'passes on the endpoint refusal for a contradictory row' do
      level

      result = tool.call(rows: [row(count_on_hand: 10, adjustment: 5)])

      expect(result[:error]).to be_present
      expect(result[:ok]).to be_nil
    end

    it 'is withheld from a caller who cannot write stock' do
      read_only = Spree::ApiKey.create!(
        name: 'API key 2',
        server_side: false,
        key_type: 'secret',
        store: store,
        scopes: ['read_stock']
      )
      read_context = Spree::AgentTools::Context.new(store: store, api_key: read_only,
                                                    request_headers: agent_headers_for_key(read_only))

      expect(tool(read_context)).to be_nil
    end

    # Another store's shelf is resolved through this store's scope, so the row
    # names nothing and nothing changes.
    it 'leaves another store\'s shelf alone' do
      theirs = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: Spree::Store.create!(name: 'Other Store 1', url: 'other1.example.com', mail_from_address: 'no-reply@example.com',
                                    default_currency: 'USD', supported_currencies: 'USD,EUR,GBP', code: "other-#{SecureRandom.hex(4)}")
      ).variants.first
      their_location = Spree::StockLocation.create!(
        name: 'Location 2',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false,
        store: theirs.product.store
      )
      their_level = Spree::StockLevel.find_or_create_by!(variant: theirs, stock_location: their_location) do |record|
        record.count_on_hand = 7
      end

      tool.call(rows: [{ 'variant_id' => theirs.prefixed_id,
                         'stock_location_id' => their_location.prefixed_id,
                         'count_on_hand' => 999 }])

      expect(their_level.reload.count_on_hand).to eq(7)
    end
  end
end
