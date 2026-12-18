require 'spec_helper'

# The store resource map is written by hand, so this holds it to the routes:
# every Store API action is either reachable by a storefront tool or excluded
# with a reason. A Store endpoint added without deciding is a failure here,
# because the store MCP server is reachable by anyone holding a public key.
RSpec.describe Spree::AgentTools::StoreResourceMap do
  let(:prefix) { 'spree/api/v3/store/' }

  let(:store_routes) do
    Spree::Core::Engine.routes.routes.filter_map do |route|
      controller = route.defaults[:controller].to_s
      next unless controller.start_with?(prefix)

      [controller.delete_prefix(prefix), route.defaults[:action].to_s]
    end.uniq
  end

  def described?(controller, action)
    described_class.all.any? { |entry| entry.controller == controller && entry.paths.key?(action.to_sym) } ||
      described_class::EXCLUDED.key?(controller) ||
      described_class::EXCLUDED.key?("#{controller}##{action}")
  end

  it 'describes every Store API action' do
    expect(store_routes).to include(%w[products index], %w[carts create])
    undescribed = store_routes.reject { |controller, action| described?(controller, action) }.map { |pair| pair.join('#') }

    expect(undescribed).to be_empty, "Add these to StoreResourceMap::ENTRIES or EXCLUDED with a reason: #{undescribed}"
  end

  it 'gives every exclusion a reason' do
    expect(described_class::EXCLUDED.values).to all(be_present)
  end

  it 'points every entry at the controller and action that serve it' do
    described_class::ENTRIES.each do |entry|
      entry.paths.each do |action, path|
        routed = Spree::Core::Engine.routes.recognize_path(path.gsub(/:[a-z_]+/, 'x'), method: :get)

        expect(routed).to include(controller: "#{prefix}#{entry.controller}", action: action.to_s)
      end
    end
  end

  it 'maps only Store API paths' do
    expect(described_class.all.flat_map { |entry| entry.paths.values }).to all(start_with('/api/v3/store/'))
  end
end
