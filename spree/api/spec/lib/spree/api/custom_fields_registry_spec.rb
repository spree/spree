require 'spec_helper'

# A merchant is offered a custom field on every registered type, so each one
# must be writable through the Admin API and readable back with its record.
RSpec.describe 'The custom fields registry' do
  # Route segments that differ from the model's own name.
  let(:route_segments) { { Spree.customer_class.name => 'customer', 'Spree::Category' => 'category', 'Spree::Media' => 'medium' } }
  let(:serializer_names) { { Spree.customer_class.name => 'customer' } }
  # Written with the line itself, through the order's item update.
  let(:written_with_their_record) { %w[Spree::LineItem] }

  def registered
    Spree.custom_fields.enabled_resources
  end

  def route_segment(klass)
    route_segments.fetch(klass.name) { klass.model_name.element }
  end

  it 'lists only types with a custom fields route on the Admin API' do
    unrouted = registered.reject do |klass|
      path = "/api/v3/admin/#{route_segment(klass).pluralize}/abc/custom_fields"
      Spree::Core::Engine.routes.recognize_path(path, method: :get)[:controller] == 'spree/api/v3/admin/custom_fields'
    rescue ActionController::RoutingError
      false
    end

    expect(unrouted.map(&:name)).to match_array(written_with_their_record)
  end

  it 'lists only types whose Admin serializer answers expand=custom_fields' do
    without_expand = registered.reject do |klass|
      serializer = Spree.api.public_send(:"admin_#{serializer_names.fetch(klass.name) { klass.model_name.element }}_serializer")
      serializer._attributes.key?(:custom_fields)
    end

    expect(without_expand.map(&:name)).to be_empty
  end
end
