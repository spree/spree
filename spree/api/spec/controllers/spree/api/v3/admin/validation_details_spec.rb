require 'spec_helper'

# Anonymous controllers that render one deliberately-invalid record, so the
# two branches' 422 payloads can be compared side by side.
class Spree::Api::V3::Admin::ValidationProbeController < Spree::Api::V3::Admin::BaseController
  skip_scope_check!

  def create
    render_validation_error(probe_errors)
  end

  private

  def probe_errors
    probe = Spree::Api::V3::Admin::ValidationProbe.new(quantity: -1, handle: 'lower case')
    probe.validate
    probe.errors.add(:base, 'Something specific went wrong')
    # A validation may pass its own `code:` option; ActiveModel keeps it in
    # `details` alongside the error symbol.
    probe.errors.add(:sku, :taken, code: 'supplier-side', message: 'is already taken')
    # A Spree code: its copy lives under `spree.errors.messages`, where Rails
    # never looks for a default. The message is still that code's own text.
    probe.errors.add(:seller, :seller_delivery_method_provider,
                     message: I18n.t('spree.errors.messages.seller_delivery_method_provider'))
    # A Rails code whose default interpolates, added with a message but
    # without the value that default wants.
    probe.errors.add(:weight, :greater_than, message: 'must be more than zero')
    probe.errors
  end
end

class Spree::Api::V3::Admin::ValidationProbe
  include ActiveModel::Model

  attr_accessor :name, :quantity, :sku, :handle, :seller, :weight

  validates :name, presence: true
  validates :quantity, numericality: { greater_than: 0 }
  # Same `:invalid` code as any format check, but with its own wording — the
  # shape the `specific` flag exists to describe.
  validates :handle, format: { with: /\A[A-Z]+\z/, message: 'must be upper case letters' },
                     allow_nil: true
end

class Spree::Api::V3::Store::ValidationProbeController < Spree::Api::V3::Store::BaseController
  def create
    probe = Spree::Api::V3::Admin::ValidationProbe.new(quantity: -1)
    probe.validate
    render_validation_error(probe.errors)
  end
end

RSpec.describe Spree::Api::V3::Admin::ValidationDetails, type: :controller do
  use_record_fixtures

  render_views

  describe 'the Admin API' do
    controller(Spree::Api::V3::Admin::ValidationProbeController) do
      skip_scope_check!
    end

    include_context 'API v3 Admin'

    before do
      routes.draw { post 'create' => 'spree/api/v3/admin/validation_probe#create' }
      request.headers['X-Spree-Api-Key'] = secret_api_key.plaintext_token
    end

    let(:details) { json_response['error']['details'] }

    it 'names the Rails error code beside the message' do
      post :create

      expect(response).to have_http_status(:unprocessable_content)
      expect(details['name']).to eq(
        [{ 'code' => 'blank', 'message' => "can't be blank", 'specific' => false }]
      )
    end

    it "carries the validation's interpolation values so the client can build its own sentence" do
      post :create

      # `count` is what "must be greater than 0" interpolates — without it a
      # translated message cannot name the boundary it is describing.
      expect(details['quantity'].first).to include('code' => 'greater_than', 'count' => 0)
    end

    it 'reports a null code for a message added as a bare string' do
      post :create

      # Nothing to translate: the dashboard falls back to rendering `message`.
      expect(details['base']).to eq(
        [{ 'code' => nil, 'message' => 'Something specific went wrong', 'specific' => false }]
      )
    end

    it "reports the Rails error code even when the validation carries a code of its own" do
      post :create

      # The validation's own `code:` is interpolation data, not the error
      # identity — it must not displace the symbol the dashboard translates.
      expect(details['sku'].first).to include('code' => 'taken', 'message' => 'is already taken')
    end

    it 'marks a message the model worded itself, so a client keeps it' do
      post :create

      # `invalid` is generic; this message is not. A client translating the
      # code alone would replace "must be upper case letters" with "is
      # invalid", so the server says which it is.
      expect(details['handle']).to include(
        hash_including('code' => 'invalid', 'specific' => true)
      )
    end

    it 'does not mark a code whose copy Rails has no default for' do
      post :create

      # Every Spree code is this shape. `generate_message` answers a
      # "Translation missing" string for them rather than raising, so a naive
      # comparison would call all of them overrides and the dashboard would
      # skip the translations it holds.
      expect(details['seller'].first).to include(
        'code' => 'seller_delivery_method_provider', 'specific' => false
      )
    end

    it 'answers 422, not 500, when a code default wants a value the error omits' do
      post :create

      # Rebuilding "must be greater than %{count}" without its count raises.
      # Escaping the formatter would turn every such validation into a 500.
      expect(response).to have_http_status(:unprocessable_content)
      expect(details['weight'].first).to include(
        'code' => 'greater_than', 'message' => 'must be more than zero', 'specific' => false
      )
    end

    it "does not mark a message that is only the code's own default" do
      post :create

      # The dashboard translates these, and must be able to tell them apart
      # from an override in a store trading in any language.
      expect(details['name'].first).to include('code' => 'blank', 'specific' => false)
    end

    it 'keeps the readable summary for clients that do not translate' do
      post :create

      expect(json_response['error']['message']).to include("Name can't be blank")
    end

    describe 'the rejected value' do
      let(:definition) do
        Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          key: 'title',
          label: 'Title'
        )
      end
      let(:custom_field) do
        Spree::CustomField.create!(
          type: 'Spree::CustomFields::ShortText',
          resource: spree_products(:shirt),
          custom_field_definition: definition,
          value: 'wool'
        )
      end

      def details_of(record)
        allow(controller).to receive(:probe_errors).and_return(record.errors)
        post :create
        json_response['error']['details']
      end

      it 'reports a taken foreign key as the prefixed id the client sent, never the raw primary key' do
        duplicate = Spree::CustomField.new(resource: custom_field.resource, custom_field_definition_id: definition.prefixed_id, value: 'cotton')
        duplicate.validate

        expect(details_of(duplicate)['custom_field_definition_id'].first).to include('code' => 'taken', 'value' => definition.prefixed_id)
      end

      it "keeps a custom field value's code when its error is reported on the record that owns it" do
        length = Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          label: 'Title',
          key: 'code',
          validations: { max: 3 }
        )
        choice = Spree::CustomFieldDefinition.create!(
          namespace: 'custom',
          resource_type: 'Spree::Product',
          field_type: 'Spree::CustomFields::Choice',
          label: 'Grade',
          key: 'grade',
          validations: { choices: [{ value: 'a', label: 'Grade A' }] }
        )
        refused = lambda do |definition, value|
          product = Spree::Product.create!(
            name: "Product #{SecureRandom.hex(3)}",
            sku: "PRODUCT-#{SecureRandom.hex(3)}",
            status: 'active',
            prices: [{ currency: 'USD', amount: 19.99 }]
          )
          expect { product.update(custom_fields: [{ custom_field_definition_id: definition.prefixed_id, value: value }]) }.
            to raise_error(ActiveRecord::RecordInvalid)
          details_of(product)
        end
        length_details = refused.call(length, 'too long')
        choice_details = refused.call(choice, 'not offered')

        # `too_long` is a Rails code the dashboard translates, so it carries the `count` that translation reads.
        expect(length_details['custom_fields[0].value'].first).to include(
          'code' => 'too_long', 'count' => 3, 'message' => 'is too long (maximum is 3 characters)', 'specific' => false
        )
        expect(choice_details['custom_fields[0].value'].first).to include('code' => 'choice_not_offered', 'value' => 'not offered')
      end

      it 'reports both halves of a polymorphic reference the way the API writes them' do
        custom_field.errors.add(:resource_id, :taken, value: custom_field.resource_id)
        custom_field.errors.add(:resource_type, :inclusion, value: custom_field.resource_type)
        details = details_of(custom_field)

        expect(details['resource_id'].first).to include('value' => custom_field.resource.prefixed_id)
        expect(details['resource_type'].first).to include('value' => 'product')
      end

      it 'reports a record as its prefixed id rather than its columns' do
        # `validates :variant, uniqueness:` records the variant itself, which
        # would otherwise be rendered as every column the row has.
        taken = Spree::WishlistItem.create!(
          variant: spree_variants(:cap),
          wishlist: Spree::Wishlist.create!(customer: spree_customers(:jane), name: 'Wishlist 1')
        )
        duplicate = Spree::WishlistItem.new(wishlist: taken.wishlist, variant: taken.variant, quantity: 1)
        duplicate.validate

        expect(details_of(duplicate)['variant'].first).to include('code' => 'taken', 'value' => taken.variant.prefixed_id)
      end

      it 'reports a taken type as its short name, never the class name' do
        taken = Spree::Promotion::Rules::Currency.create!(
          promotion: Spree::Promotion.create!(name: 'Promo', code: 'SAVE10', starts_at: 1.hour.ago)
        )
        duplicate = Spree::Promotion::Rules::Currency.new(promotion: taken.promotion)
        duplicate.validate

        expect(details_of(duplicate)['type'].first).to include('code' => 'taken', 'value' => 'currency')
      end

      it 'leaves the value out when the record it names has no prefixed id' do
        # An extension's model may not declare `has_prefix_id`.
        allow(Spree::CustomFieldDefinition).to receive(:_prefix_id_prefix).and_return(nil)
        custom_field.errors.add(:custom_field_definition_id, :taken, value: definition.id)

        expect(details_of(custom_field)['custom_field_definition_id']).to eq(
          [{ 'code' => 'taken', 'message' => 'has already been taken', 'specific' => false }]
        )
      end

      it 'reports a column the model declares as holding class names by its short name' do
        definition.errors.add(:resource_type, :inclusion, value: 'Spree::Product')

        expect(details_of(definition)['resource_type'].first).to include('code' => 'inclusion', 'value' => 'product')
      end

      it 'leaves the value out when a rejected id has no prefixed form' do
        custom_field.errors.add(:custom_field_definition_id, :greater_than, count: 0, value: -1)

        details = details_of(custom_field)

        expect(response).to have_http_status(:unprocessable_content)
        expect(details['custom_field_definition_id']).to eq(
          [{ 'count' => 0, 'code' => 'greater_than', 'message' => 'must be greater than 0', 'specific' => false }]
        )
      end

      it 'keeps a rejected value that is not a reference' do
        custom_field.errors.add(:value, :inclusion, value: 'wool')

        expect(details_of(custom_field)['value'].first).to include('code' => 'inclusion', 'value' => 'wool')
      end
    end
  end

  describe 'the Store API' do
    controller(Spree::Api::V3::Store::ValidationProbeController) do
    end

    include_context 'API v3 Store'

    before do
      routes.draw { post 'create' => 'spree/api/v3/store/validation_probe#create' }
      request.headers['X-Spree-Api-Key'] = api_key.token
    end

    it 'keeps the flat message shape it has always had' do
      post :create

      # Deliberately unchanged: the richer shape is an Admin-only override, so
      # storefronts reading `details[attr][0]` as a string keep working.
      expect(json_response['error']['details']['name']).to eq(["can't be blank"])
    end
  end
end
