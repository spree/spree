require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::Carts::ItemsController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'

  let(:product) { spree_products(:shirt) }
  let(:variant) { Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
  let!(:order) { spree_carts(:empty).tap { |cart| cart.update!(customer: user) } }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
    request.headers['Authorization'] = "Bearer #{jwt_token}"
  end

  # Adding to a cart prices tax, so a tax engine that fails has to answer as a
  # refusal a storefront can read. Escaping as a 500 with an HTML body is
  # indistinguishable from a platform bug, which is the failure this maps away.
  describe 'when the tax engine fails' do
    it 'refuses the change and says a retry is worth trying' do
      allow_any_instance_of(Spree::Cart).to receive(:tax_provider).
        and_raise(Spree::Tax::ProviderUnavailable.new('Failed to open TCP connection'))

      post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 1 }

      # 503, not 422: nothing is wrong with the request, and it is the status a
      # client retries — the SDK retries on status, not on our error code.
      expect(response).to have_http_status(:service_unavailable)
      expect(json_response['error']['code']).to eq('tax_provider_unavailable')
      # Our endpoint is named in the underlying message, so it stays in the
      # error tracker rather than going to the customer.
      expect(json_response['error']['message']).not_to include('TCP')
    end

    it 'passes on what the engine said when it refused the request itself' do
      allow_any_instance_of(Spree::Cart).to receive(:tax_provider).
        and_raise(Spree::Tax::CalculationRefused.new('Zip is not valid for the state'))

      post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 1 }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['code']).to eq('tax_calculation_refused')
      expect(json_response['error']['message']).to eq('Zip is not valid for the state')
    end
  end

  describe 'POST #create' do
    # A cart keeps the company it named after the membership behind it is
    # gone, so the price is decided by the buyer's standing now — not by what
    # the cart was allowed to name back then.
    context 'when the buyer was removed from the company the cart names' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
      let(:membership) { Spree::CompanyMembership.create!(company: company, customer: user) }
      let(:product) { spree_products(:lamp).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 50 }]) } }
      let(:variant) { product.default_variant }

      before do
        price_list = Spree::PriceList.create!(name: 'Price List 1', store: store, status: 'active')
        Spree::Price.create!(variant: variant, currency: order.currency, amount: 5, price_list: price_list)
        Spree::CatalogAssignment.create!(
          catalog: Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store, price_list: price_list),
          assignable: company
        )
        membership
        order.update!(company: company)
      end

      it 'charges the company price while the membership stands' do
        post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 1 }

        expect(response).to have_http_status(:created)
        expect(order.line_items.reload.first.price).to eq(5)
      end

      it 'charges the list price once it is gone' do
        membership.destroy!

        post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 1 }

        expect(response).to have_http_status(:created)
        expect(order.line_items.reload.first.price).to eq(50)
      end
    end

    # An excluded product does not exist in that market, so its variant is
    # not found rather than refused (docs/plans/6.1-product-market-availability.md).
    it "does not find a variant the cart's market excludes" do
      product.update!(market_availability: 'all_except', market_ids: [order.market.prefixed_id])

      expect {
        post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 1 }
      }.not_to change(Spree::LineItem, :count)

      expect(response).to have_http_status(:not_found)
    end

    it 'adds a line item and returns updated cart' do
      expect do
        post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 2 }
      end.to change(Spree::LineItem, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(json_response['id']).to start_with('cart_')
      expect(json_response['total_quantity']).to eq(2)
    end

    it 'drops a batch coupon code another cart has taken, with a warning' do
      promotion = Spree::Promotion.create!(name: 'Promo', starts_at: 1.hour.ago, multi_codes: true, number_of_codes: 1, kind: :coupon_code,
                                           store: store)
      Spree::Promotion::Actions::CreateItemAdjustments.create!(promotion: promotion,
                                                               calculator: Spree::Calculator::FlatRate.new(preferred_amount: 10))
      coupon_code = promotion.coupon_codes.first
      coupon_code.update!(cart: spree_carts(:other_empty))
      order.update_columns(coupon_code: coupon_code.code)

      post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 2 }

      expect(response).to have_http_status(:created)
      expect(json_response['coupon_code']).to be_nil
      expect(json_response['warnings'].map { |warning| warning['code'] }).to include('coupon_code_unavailable')
    end

    it 'defaults quantity to 1' do
      post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id }

      expect(response).to have_http_status(:created)
      expect(json_response['total_quantity']).to eq(1)
    end

    # `options` could once replace the checked variant after it was priced,
    # buying an expensive item at a cheap one's price.
    it 'ignores a variant or quantity sent in options' do
      expensive = Spree::Variant.create!(sku: 'SKU-2', product: product, prices: [{ currency: 'USD', amount: 2000 }])

      post :create, params: {
        cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 1,
        options: { variant_id: expensive.id, quantity: 50 }
      }

      expect(response).to have_http_status(:created)
      line_item = order.reload.line_items.first
      expect(line_item.variant).to eq(variant)
      expect(line_item.quantity).to eq(1)
    end

    # A completion attempt fixed the cart's totals and is off at the gateway —
    # a mutation landing in that window would complete the cart with different
    # totals than the ones being charged.
    context 'while a completion holds the cart' do
      before { order.update_column(:completing_at, Time.current) }

      it 'refuses the mutation with a conflict' do
        expect do
          post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id }
        end.not_to change(Spree::LineItem, :count)

        expect(response).to have_http_status(:conflict)
        expect(json_response['error']['code']).to eq('completion_in_progress')
      end

      it 'allows the mutation once the claim is stale' do
        order.update_column(:completing_at, 10.minutes.ago)

        post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id }

        expect(response).to have_http_status(:created)
      end
    end

    it 'returns updated totals' do
      post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 2 }

      expect(json_response['item_total'].to_f).to be > 0
    end

    context 'with metadata' do
      it 'adds a line item with metadata' do
        post :create, params: {
          cart_id: order.prefixed_id,
          variant_id: variant.prefixed_id,
          quantity: 1,
          metadata: { 'gift_note' => 'Happy Birthday!' }
        }

        expect(response).to have_http_status(:created)
        line_item = order.reload.line_items.last
        expect(line_item.metadata).to eq({ 'gift_note' => 'Happy Birthday!' })
      end
    end

    context 'with spree token (guest)' do
      let(:guest_order) { spree_carts(:other_empty).tap { |cart| cart.update!(customer: nil) } }

      before { request.headers['Authorization'] = nil }

      it 'adds line item with valid spree token' do
        request.headers['x-spree-token'] = guest_order.token
        post :create, params: { cart_id: guest_order.prefixed_id, variant_id: variant.prefixed_id, quantity: 1 }

        expect(response).to have_http_status(:created)
      end

      it 'returns forbidden without spree token' do
        post :create, params: { cart_id: guest_order.prefixed_id, variant_id: variant.prefixed_id, quantity: 1 }

        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'validation errors' do
      it 'returns error for invalid variant' do
        post :create, params: { cart_id: order.prefixed_id, variant_id: 'invalid_0', quantity: 1 }

        expect(response).to have_http_status(:not_found)
      end
    end

    # The same answer a product read gives: a variant the listing would not
    # show this buyer reads as missing.
    context 'with a variant the buyer cannot order' do
      it "refuses a product outside the buyer's catalogs" do
        company = Spree::Company.create!(name: 'Acme Corp 2', store: store)
        catalog = Spree::Catalog.create!(name: 'Wholesale Catalog 2', active: true, store: store)
        Spree::CatalogProduct.create!(catalog: catalog, product: spree_products(:cap))
        Spree::CatalogAssignment.create!(catalog: catalog, assignable: company)
        Spree::CompanyMembership.create!(company: company, customer: user)

        expect {
          post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id }
        }.not_to change(Spree::LineItem, :count)

        expect(response).to have_http_status(:not_found)
      end

      it "refuses a product not published on the cart's channel" do
        product.product_publications.destroy_all

        post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end

      it "refuses a product already unpublished from the cart's channel" do
        product.product_publications.update_all(unpublished_at: 1.hour.ago)

        post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id }

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'gift card recipients' do
    let(:gift_card_variant) { spree_products(:cap).tap { |product| product.update!(gift_card: true) }.default_variant }
    let(:recipient) { { email: 'friend@example.com', name: 'Alex', message: 'Enjoy' } }

    it 'records who the card is for and returns it on the line' do
      post :create, params: { cart_id: order.prefixed_id, variant_id: gift_card_variant.prefixed_id, recipient: recipient }

      expect(response).to have_http_status(:created)
      item = json_response['items'].sole
      expect(item['gift_card']).to be(true)
      expect(item['recipient']).to include('email' => 'friend@example.com', 'name' => 'Alex', 'message' => 'Enjoy', 'send_at' => nil)
    end

    it 'gives a second recipient their own line' do
      post :create, params: { cart_id: order.prefixed_id, variant_id: gift_card_variant.prefixed_id, recipient: recipient }
      post :create, params: {
        cart_id: order.prefixed_id, variant_id: gift_card_variant.prefixed_id, recipient: recipient.merge(email: 'sam@example.com')
      }

      expect(json_response['items'].map { |item| item['recipient']['email'] }).to contain_exactly('friend@example.com', 'sam@example.com')
    end

    it 'refuses a recipient on anything but a gift card' do
      post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, recipient: recipient }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['message']).to include('A recipient can only be given for a gift card.')
    end

    it 'refuses an invalid email' do
      post :create, params: { cart_id: order.prefixed_id, variant_id: gift_card_variant.prefixed_id, recipient: { email: 'nope' } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(order.line_items.reload).to be_empty
    end

    context 'with two lines for the same denomination' do
      let!(:for_alex) { Spree::LineItem.create!(quantity: 1, price: 10, cart: order, order: nil, variant: gift_card_variant) }
      let!(:for_sam) { Spree::LineItem.create!(quantity: 1, price: 10, cart: order, order: nil, variant: gift_card_variant) }

      before do
        for_alex.assign_gift_card_recipient(email: 'alex@example.com')
        for_sam.assign_gift_card_recipient(email: 'sam@example.com')
      end

      it 'changes the quantity of the line named in the path' do
        patch :update, params: { cart_id: order.prefixed_id, id: for_sam.prefixed_id, quantity: 3 }

        expect(response).to have_http_status(:ok)
        expect(for_sam.reload.quantity).to eq(3)
        expect(for_alex.reload.quantity).to eq(1)
      end

      it 'replaces the recipient of that line' do
        patch :update, params: { cart_id: order.prefixed_id, id: for_sam.prefixed_id, recipient: { email: 'jo@example.com', name: 'Jo' } }

        expect(response).to have_http_status(:ok)
        recipient = for_sam.reload.gift_card_recipient
        expect([recipient.email, recipient.name]).to eq(['jo@example.com', 'Jo'])
      end

      it 'clears what the new recipient leaves out' do
        for_sam.assign_gift_card_recipient(email: 'sam@example.com', message: 'For Sam only')

        patch :update, params: { cart_id: order.prefixed_id, id: for_sam.prefixed_id, recipient: { email: 'jo@example.com' } }

        expect(for_sam.reload.gift_card_recipient.message).to be_nil
      end

      it 'keeps the recipient when the quantity is refused' do
        patch :update, params: { cart_id: order.prefixed_id, id: for_sam.prefixed_id, quantity: 0, recipient: { email: 'jo@example.com' } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(for_sam.reload.gift_card_recipient.email).to eq('sam@example.com')
      end

      it 'removes the line named in the path' do
        delete :destroy, params: { cart_id: order.prefixed_id, id: for_sam.prefixed_id }

        expect(order.line_items.reload).to contain_exactly(for_alex)
      end
    end

    it 'refuses a recipient on an existing line that is not a gift card' do
      line_item = Spree::LineItem.create!(quantity: 1, price: 10, cart: order, order: nil, variant: variant)

      patch :update, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id, recipient: recipient }

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe 'PATCH #update' do
    let!(:line_item) { Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 1) }

    it 'updates line item quantity and returns updated cart' do
      patch :update, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id, quantity: 5 }

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to start_with('cart_')
      expect(line_item.reload.quantity).to eq(5)
    end

    it 'returns updated totals' do
      original_total = order.item_total
      patch :update, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id, quantity: 5 }

      expect(json_response['item_total'].to_f).to be > original_total
    end

    # The market's tax provider can change while the cart is open; the old
    # provider's rows must not stay on the cart at their old amount.
    context 'after the market switches away from Spree tax rates' do
      let(:market) do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('FR')],
          name: 'Market 1',
          currency: 'USD',
          default_locale: 'en',
          store: store
        )
      end

      before do
        stub_const('SpecDisconnectedTaxProvider', Class.new(Spree::TaxProvider::Base) do
          def estimate(owner, _items = nil, **)
            owner.tax_lines.where(provider_id: self.class.api_type).delete_all
          end
        end)
        Spree.tax_providers << SpecDisconnectedTaxProvider

        order.update_column(:market_id, market.id)
        Spree::TaxRate.create!(
          name: 'Tax Rate 1',
          store: store,
          country_code: order.reload.tax_country.iso,
          amount: 0.07,
          tax_category: line_item.tax_category
        )
        order.recalculate_totals!
        expect(order.reload.tax_total).to be_positive

        market.update!(tax_provider: 'SpecDisconnectedTaxProvider')
      end

      after { Spree.tax_providers.delete(SpecDisconnectedTaxProvider) }

      it 'leaves no Spree tax rates line on the cart' do
        patch :update, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id, quantity: 2 }
        patch :update, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id, quantity: 3 }

        expect(response).to have_http_status(:ok)
        order.reload
        expect(order.tax_lines).to be_empty
        expect(order.tax_total).to eq(0)
        expect(order.total).to eq(order.item_total + order.delivery_total)
      end
    end

    context 'with metadata' do
      it 'updates line item metadata' do
        patch :update, params: {
          cart_id: order.prefixed_id,
          id: line_item.prefixed_id,
          metadata: { 'gift_note' => 'Happy Birthday!' }
        }

        expect(response).to have_http_status(:ok)
        expect(line_item.reload.metadata).to eq({ 'gift_note' => 'Happy Birthday!' })
      end

      it 'updates metadata and quantity together' do
        patch :update, params: {
          cart_id: order.prefixed_id,
          id: line_item.prefixed_id,
          quantity: 3,
          metadata: { 'gift_note' => 'Happy Birthday!' }
        }

        expect(response).to have_http_status(:ok)
        line_item.reload
        expect(line_item.quantity).to eq(3)
        expect(line_item.metadata).to eq({ 'gift_note' => 'Happy Birthday!' })
      end
    end

    context 'error handling' do
      it 'returns not found for non-existent line item' do
        patch :update, params: { cart_id: order.prefixed_id, id: 'li_nonexistent', quantity: 5 }

        expect(response).to have_http_status(:not_found)
      end

      # Zero removes the row in the upsert vocabulary, but this endpoint
      # documents quantity >= 1 and DELETE is how a client removes an item.
      [0, -1].each do |quantity|
        it "rejects a quantity of #{quantity} instead of deleting the item" do
          expect do
            patch :update, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id, quantity: quantity }
          end.not_to change(Spree::LineItem, :count)

          expect(response).to have_http_status(:unprocessable_content)
          expect(json_response['error']['code']).to eq('invalid_quantity')
        end
      end
    end
  end

  describe 'DELETE #destroy' do
    let!(:line_item) { Spree::LineItem.create!(quantity: 1, price: 10, order: order, variant: variant) }

    it 'removes line item and returns updated cart' do
      expect do
        delete :destroy, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id }
      end.to change(Spree::LineItem, :count).by(-1)

      expect(response).to have_http_status(:ok)
      expect(json_response['id']).to start_with('cart_')
    end

    # The gateway already took the buyer's money for this cart: emptied, it
    # could never complete and the buyer stayed charged without an order
    # (SANDBOX-V2-1Y).
    context 'when a payment session has settled' do
      before do
        Spree::PaymentSessions::Bogus.create!(
          payment_method: spree_payment_methods(:credit_card),
          external_id: 'bogus_1',
          external_data: { 'client_secret' => 'bogus_secret_1' },
          status: 'pending',
          currency: 'USD',
          cart: order,
          amount: 10
        ).update_column(:status, 'completed')
      end

      it 'refuses the removal with a conflict' do
        expect do
          delete :destroy, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id }
        end.not_to change(Spree::LineItem, :count)

        expect(response).to have_http_status(:conflict)
        expect(json_response['error']['code']).to eq('completion_in_progress')
      end
    end

    context 'error handling' do
      it 'returns not found for non-existent line item' do
        delete :destroy, params: { cart_id: order.prefixed_id, id: 'li_nonexistent' }

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'fields customers fill in' do
    let(:product_type) { Spree::ProductType.create!(name: 'Baseball Cap 1', store: store) }
    let(:product) { spree_products(:cap).tap { |product| product.update!(product_type: product_type, name: 'Signet ring') } }
    let!(:engraving) do
      Spree::CustomFieldDefinition.create!(
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::LineItem',
        key: 'engraving',
        label: 'Engraving',
        storefront_writable: true,
        store: store,
        namespace: 'custom',
        validations: { max: 12 }
      )
    end

    before { product_type.product_type_custom_field_definitions.create!(custom_field_definition: engraving, required: true) }

    def add(value)
      post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 1,
                              custom_fields: [{ key: 'custom.engraving', value: value }], expand: 'items.custom_fields' }
    end

    it 'keeps two engravings of one variant on two lines and reads them back' do
      add('Anna')
      add('Ben')

      expect(response).to have_http_status(:created)
      values = json_response['items'].map { |item| item['custom_fields'].map { |field| field['value'] } }
      expect(values).to contain_exactly(['Anna'], ['Ben'])
    end

    it 'names a line that still lacks a field its product requires' do
      post :create, params: { cart_id: order.prefixed_id, variant_id: variant.prefixed_id, quantity: 1 }

      line_item = order.reload.line_items.sole
      expect(json_response['requirements']).to include(
        a_hash_including('field' => 'custom.engraving', 'code' => 'custom_field_required', 'line_item_id' => line_item.prefixed_id)
      )
    end

    it "refuses a value that breaks the field's rules, naming the field" do
      add('A' * 13)

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']).to have_key('custom_fields.custom.engraving')
      expect(json_response['error']['message']).to include('Engraving is too long')
      expect(order.reload.line_items).to be_empty
    end

    it 'refuses a field the product does not take' do
      post :create, params: { cart_id: order.prefixed_id, variant_id: spree_variants(:large_mug).prefixed_id, quantity: 1,
                              custom_fields: [{ key: 'custom.engraving', value: 'Anna' }] }

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']).to have_key('custom_fields.custom.engraving')
    end

    it 'changes the values of the line it names, in place' do
      add('Anna')
      line_item = order.reload.line_items.sole

      patch :update, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id,
                               custom_fields: [{ key: 'custom.engraving', value: 'Ben' }] }

      expect(response).to have_http_status(:ok)
      expect(line_item.reload.get_custom_field('custom.engraving').value).to eq('Ben')

      patch :update, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id, quantity: 2,
                               custom_fields: [{ key: 'custom.engraving', value: 'A' * 13 }] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']).to have_key('custom_fields.custom.engraving')
      expect(json_response['error']['message']).to include('Engraving is too long')
      expect(line_item.reload.quantity).to eq(1)
    end

    it 'changes the quantity of, and removes, only the line it names' do
      add('Anna')
      add('Ben')
      anna, ben = order.reload.line_items.sort_by(&:id)

      patch :update, params: { cart_id: order.prefixed_id, id: ben.prefixed_id, quantity: 3 }
      expect(ben.reload.quantity).to eq(3)
      expect(anna.reload.quantity).to eq(1)

      delete :destroy, params: { cart_id: order.prefixed_id, id: ben.prefixed_id }
      expect(order.reload.line_items).to eq([anna])
    end
  end

  describe 'a validate hook vetoing an item' do
    let!(:line_item) { Spree::LineItem.create!(price: 10, order: order, variant: variant, quantity: 1) }

    after { Spree.hooks.clear! }

    # Every non-increment mutation runs the same hook, so one handler covers
    # the quantity editor and the remove button alike.
    it 'reports a rejected quantity change as a warning and leaves the item alone' do
      Spree.hooks.register('carts.upsert_items.validate') do |flow|
        flow.errors.add(:quantity, :purchase_limit_exceeded, message: 'at most 3 per item')
        flow.reject!
      end

      patch :update, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id, quantity: 9 }

      expect(response).to have_http_status(:ok)
      expect(line_item.reload.quantity).to eq(1)

      warning = json_response['warnings'].sole
      expect(warning['code']).to eq('purchase_limit_exceeded')
      expect(warning['message']).to eq('Quantity at most 3 per item')
      expect(warning['variant_id']).to eq(variant.prefixed_id)
    end

    it 'can veto a removal' do
      Spree.hooks.register('carts.upsert_items.validate') { |flow| flow.reject!('this item is required') }

      expect do
        delete :destroy, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id }
      end.not_to change(Spree::LineItem, :count)

      expect(response).to have_http_status(:ok)
      expect(json_response['warnings'].sole['message']).to eq('this item is required')
    end

    # A cart nobody vetoed reports nothing — warnings are the exception.
    it 'reports no warnings when everything applied' do
      patch :update, params: { cart_id: order.prefixed_id, id: line_item.prefixed_id, quantity: 2 }

      expect(response).to have_http_status(:ok)
      expect(json_response['warnings']).to be_empty
      expect(line_item.reload.quantity).to eq(2)
    end
  end
end
