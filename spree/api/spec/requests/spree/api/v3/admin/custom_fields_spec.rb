require 'spec_helper'

# The parent comes from the route. A controller spec cannot show that: it
# routes every param it is given, so a `store_id` there picks the store route.
RSpec.describe 'Admin custom fields parent', type: :request do
  use_record_fixtures

  include_context 'API v3 Admin'

  let(:category) { Spree::Category.create!(name: 'Category 1') }
  let(:definition) do
    Spree::CustomFieldDefinition.create!(
      namespace: 'custom',
      storefront_visible: true,
      field_type: 'Spree::CustomFields::ShortText',
      key: 'title',
      label: 'Title',
      resource_type: 'Spree::Category'
    )
  end

  it 'keeps the routed parent when the query string names a store' do
    post "/api/v3/admin/categories/#{category.prefixed_id}/custom_fields?store_id=#{spree_stores(:other).prefixed_id}",
         params: { custom_field_definition_id: definition.prefixed_id, value: 'summer' },
         headers: bearer_headers,
         as: :json

    expect(response).to have_http_status(:created)
    expect(category.custom_fields.pluck(:value)).to eq(['summer'])
  end
end
