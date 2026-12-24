require 'spec_helper'

RSpec.describe Spree::Export, :job, type: :model do
  use_record_fixtures

  it_behaves_like 'lifecycle events' do
    let(:new_record) { Spree::Exports::Products.new(store: store, user: user, format: 'csv') }
  end

  let(:store) { @default_store }
  let(:user) { spree_admin_users(:admin) }

  let(:search_params) { nil }
  let(:export) { Spree::Exports::Products.new(store: store, user: user, format: 'csv', search_params: search_params) }

  describe '#model_class' do
    it 'returns the correct record class' do
      expect(export.model_class).to eq(Spree::Product)
    end
  end

  describe '.required_scope' do
    it 'derives the scope family from the class name' do
      expect(Spree::Exports::Products.required_scope).to eq(:products)
      expect(Spree::Exports::Customers.required_scope).to eq(:customers)
      expect(Spree::Exports::GiftCards.required_scope).to eq(:gift_cards)
    end

    it 'honors subclass overrides where the data is gated by a different scope' do
      expect(Spree::Exports::CouponCodes.required_scope).to eq(:promotions)
      expect(Spree::Exports::NewsletterSubscribers.required_scope).to eq(:customers)
      expect(Spree::Exports::ProductTranslations.required_scope).to eq(:products)
    end

    it 'returns nil on the base class (fail closed — *_all keys only)' do
      expect(Spree::Export.required_scope).to be_nil
    end
  end

  describe '#export_file_name' do
    before { export.save! }

    it 'returns the correct file name' do
      expect(export.export_file_name).to match(/products-#{export.store.code}-\d{8}\d{6}\.csv/)
    end
  end

  describe '#generate' do
    it 'generates the export' do
      export.save!
      expect { export.generate }.to change(export.attachment, :attached?).from(false).to(true)

      expect(export.attachment.content_type).to eq('text/csv')
    end

    it 'sends the export done email' do
      export.save!
      expect { export.generate }.to have_enqueued_job(ActionMailer::MailDeliveryJob)
    end

    context 'when the export has no user (created via secret API key)' do
      let(:export) { Spree::Exports::Products.new(store: store, user: nil, format: 'csv') }

      it 'still generates and attaches the CSV' do
        export.save!
        expect { export.generate }.to change(export.attachment, :attached?).from(false).to(true)
      end

      it 'does not enqueue the export done email' do
        export.save!
        expect { export.generate }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
      end
    end

    context 'when the export type is Spree::Exports::Customers' do
      let(:export) { Spree::Exports::Customers.new(store: store, user: user, format: 'csv') }

      it 'writes a row for a customer with addresses' do
        customer = spree_customers(:jane).tap { |customer| customer.update!(bill_address: spree_addresses(:home)) }
        export.save!
        export.generate

        row = CSV.parse(export.attachment.download, headers: true).find { |r| r['Email'] == customer.email }
        expect(row.to_h).to include(
          'City' => customer.bill_address.city,
          'Province Code' => customer.bill_address.state_code,
          'Country Code' => customer.bill_address.country.iso
        )
      end
    end

    # Header and value rows are built in different objects, so they have to
    # agree about whose custom-field schema they describe or every value
    # column silently shifts.
    describe 'custom field columns' do
      let!(:mine) do
        Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          store: store,
          resource_type: 'Spree::Product',
          namespace: 'custom',
          key: 'material'
        )
      end
      let!(:theirs) do
        Spree::CustomFieldDefinition.create!(
          label: 'Custom Field',
          field_type: 'Spree::CustomFields::ShortText',
          storefront_visible: true,
          store: spree_stores(:other),
          resource_type: 'Spree::Product',
          namespace: 'custom',
          key: 'supplier'
        )
      end
      let!(:product) { spree_products(:shirt) }

      def generated_rows
        export.save!
        export.generate
        ::CSV.parse(export.attachment.download)
      end

      it 'names only the exporting store definitions in the header' do
        headers, = generated_rows

        expect(headers).to include('custom_field.custom.material')
        expect(headers).not_to include('custom_field.custom.supplier')
      end

      it 'lines each value up under its own header' do
        product.set_custom_field(mine, 'Wool-Blend')

        headers, *rows = generated_rows
        column = headers.index('custom_field.custom.material')

        expect(rows.map { |values| values[column] }).to include('Wool-Blend')
      end
    end
  end

  describe '#scope' do
    let(:seller) { spree_sellers(:northwind) }
    let(:other_seller) { spree_sellers(:lakeside) }

    context 'when the export belongs to a seller' do
      let(:export) { Spree::Exports::Orders.new(format: 'csv', store: store, seller: seller, user: nil) }

      let!(:mine) { spree_orders(:placed).tap { |order| order.update!(seller: seller) } }
      let!(:theirs) { spree_orders(:other_placed).tap { |order| order.update!(seller: other_seller) } }

      it "narrows to that seller's own records" do
        expect(export.scope).to include(mine)
        expect(export.scope).not_to include(theirs)
      end

      it 'leaves out drafts' do
        draft = spree_orders(:draft).tap { |order| order.update!(seller: seller) }

        expect(export.scope).not_to include(draft)
      end

      # The ability grants the model class, never a subset, so a seller export
      # of something with no `for_seller` would quietly span the marketplace.
      it 'refuses a model it cannot narrow' do
        export = Spree::Exports::Customers.new(format: 'csv', store: store, seller: seller, user: nil)

        expect { export.scope }.to raise_error(Spree::Export::SellerScopeUnavailable)
      end

      # Caught at create so the caller reads a 422, rather than in the job
      # where the raise goes unrecorded and the export never becomes `done`.
      it 'is refused before it can be queued' do
        export = Spree::Exports::Customers.new(format: 'csv', store: store, seller: seller, user: nil)

        expect(export).not_to be_valid
        expect(export.errors[:type]).to be_present
      end

      it 'allows a model it can narrow' do
        expect(Spree::Exports::Orders.new(format: 'csv', store: store, seller: seller, user: nil)).to be_valid
        expect(Spree::Exports::Products.new(format: 'csv', store: store, seller: seller, user: nil)).to be_valid
      end

      # Not `on: :create` — an export born without a seller passes, and
      # assigning one afterwards reaches the same raise in the job.
      it 'is refused when a seller is assigned to an existing export' do
        export = Spree::Exports::Customers.create!(format: 'csv', store: store, user: nil)

        expect { export.update!(seller: seller) }.
          to raise_error(ActiveRecord::RecordInvalid, /single seller/)
      end
    end

    context 'when the export has no seller' do
      let(:export) { Spree::Exports::Orders.new(format: 'csv', store: store, user: nil) }

      let!(:sellers_order) { spree_orders(:placed).tap { |order| order.update!(seller: seller) } }

      it 'spans the store' do
        expect(export.scope).to include(sellers_order)
      end

      it 'leaves out drafts' do
        draft = spree_orders(:draft)

        expect(export.scope).not_to include(draft)
      end
    end
  end

  # The buyer's email is withheld from every seller-facing surface; a bulk CSV
  # is the one most likely to leave the building.
  describe 'a seller export of orders' do
    let(:seller) { spree_sellers(:northwind) }
    let!(:order) { spree_orders(:placed).tap { |order| order.update!(seller: seller) } }

    let(:seller_export) { Spree::Exports::Orders.create!(format: 'csv', store: store, seller: seller, user: nil) }
    let(:operator_export) { Spree::Exports::Orders.create!(format: 'csv', store: store, user: nil) }

    def rows_for(export)
      export.generate
      ::CSV.parse(export.attachment.download, headers: true)
    end

    def operator_row
      rows_for(operator_export).find { |row| row['Number'] == order.number }
    end

    it 'leaves the buyer email out of the headers' do
      expect(seller_export.csv_headers).not_to include('Email')
    end

    it "does not write the buyer's email anywhere in the file" do
      seller_export.generate

      expect(seller_export.attachment.download).not_to include(order.email)
    end

    # The row and the header list are filtered separately, so a mismatch would
    # shift every later value into the wrong column while still looking valid.
    it 'keeps the remaining columns aligned with their headers' do
      row = rows_for(seller_export).first

      expect(row['Number']).to eq(order.number)
      expect(row['Shipping Name']).to eq(order.ship_address.full_name)
      expect(row['Billing Name']).to eq(order.bill_address.full_name)
    end

    # The file carries what the seller's order page shows, nothing more: how
    # the buyer paid the marketplace and which staff member cancelled are the
    # operator's.
    it 'carries only the columns the Seller API shows' do
      expect(seller_export.csv_headers).not_to include('Discount Code', 'Store Credit amount', 'Payment Type Used', 'Cancelled by')
      expect(operator_export.csv_headers).to include('Discount Code', 'Store Credit amount', 'Payment Type Used', 'Cancelled by')
    end

    it 'writes only the custom fields the shopper filled in, lined up with their headers' do
      shopper_field = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        store: store,
        resource_type: 'Spree::Order',
        namespace: 'checkout',
        key: 'gift_message',
        storefront_visible: true,
        storefront_writable: true
      )
      internal_field = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        store: store,
        resource_type: 'Spree::Order',
        namespace: 'internal',
        key: 'fraud_score',
        storefront_visible: false,
        storefront_writable: false
      )
      order.set_custom_field(shopper_field.full_key, 'Happy birthday')
      order.set_custom_field(internal_field.full_key, 'high risk')

      row = rows_for(seller_export).first

      expect(row.headers).to include('custom_field.checkout.gift_message')
      expect(row.headers).not_to include('custom_field.internal.fraud_score')
      expect(row['custom_field.checkout.gift_message']).to eq('Happy birthday')
      expect(seller_export.attachment.download).not_to include('high risk')
      expect(operator_row['custom_field.internal.fraud_score']).to eq('high risk')
    end

    it 'still gives the seller the addresses they ship and invoice against' do
      headers = seller_export.csv_headers

      expect(headers).to include('Shipping Address 1', 'Shipping Phone')
      expect(headers).to include('Billing Address 1')
      expect(headers).to include('Notes')
    end

    # Which orders land in the file would otherwise answer whether a buyer's
    # email matches the condition, one guess per export.
    it "ignores a condition on the buyer's email" do
      export = Spree::Exports::Orders.create!(
        format: 'csv',
        store: store,
        seller: seller,
        user: nil,
        search_params: { email_start: 'zzz' }.to_json
      )

      expect(export.records_to_export).to include(order)
    end

    it "leaves the operator's own export untouched" do
      expect(operator_export.csv_headers).to include('Email')
      expect(operator_row['Email']).to eq(order.email)
    end
  end

  describe '#records_to_export' do
    let!(:matching_products) { Array.new(3) { Spree::Product.create!(sku: "PRODUCT-#{SecureRandom.hex(3)}", status: 'active', prices: [{ currency: 'USD', amount: 19.99 }], name: 'test') } }
    let!(:non_matching_products) { Array.new(3) { Spree::Product.create!(sku: "PRODUCT-#{SecureRandom.hex(3)}", status: 'active', prices: [{ currency: 'USD', amount: 19.99 }], name: 'something else') } }

    context 'without search params' do
      it 'returns all products' do
        expect(export.records_to_export).to match_array(store.products)
      end
    end

    context 'with search params' do
      let(:search_params) { { name_cont: 'test' }.to_json }

      it 'returns matching products' do
        expect(export.records_to_export).to match_array(matching_products)
        expect(export.records_to_export.count).to eq(matching_products.count)
      end
    end

    context 'with a prefixed-id filter' do
      let(:target) { matching_products.first }
      let(:search_params) { { id_eq: target.prefixed_id }.to_json }

      it 'decodes prefixed IDs before handing to Ransack' do
        expect(export.records_to_export).to contain_exactly(target)
      end
    end

    context 'with a prefixed-id array filter' do
      let(:targets) { matching_products.first(2) }
      let(:search_params) { { id_in: targets.map(&:prefixed_id) }.to_json }

      it 'decodes each value' do
        expect(export.records_to_export).to match_array(targets)
      end
    end

    # An export runs in a job, so nothing has named a store. A scope that reads
    # the current one has to see the store being exported, not the default.
    context 'with a free-text search param' do
      it 'exports a searched customer list' do
        Spree.customer_class.create!(password: 'secret123', first_name: 'Jane', last_name: 'Doe', email: 'findme@example.com')
        customer_export = Spree::Exports::Customers.create!(
          store: store, user: user, format: 'csv', search_params: { search: 'findme' }.to_json
        )

        expect { customer_export.generate }.to change(customer_export.attachment, :attached?).from(false).to(true)
      end

      it 'exports a searched product list' do
        spree_products(:shirt).tap { |product| product.update!(name: 'Findable Widget') }
        product_export = Spree::Exports::Products.create!(
          store: store, user: user, format: 'csv', search_params: { search: 'Findable' }.to_json
        )

        expect { product_export.generate }.to change(product_export.attachment, :attached?).from(false).to(true)
      end

      it 'names the exporting store while it runs' do
        other_store = spree_stores(:other)
        Spree::Current.store = other_store
        seen = nil
        export.save!
        allow(export).to receive(:csv_headers).and_wrap_original do |original|
          seen = Spree::Current.store
          original.call
        end

        export.generate

        expect(seen).to eq(store)
        expect(Spree::Current.store).to eq(other_store)
      end
    end

    # The dashboard builds export search_params from the same filter state as
    # the products table, so a `cf_*` filter has to survive the round-trip —
    # Ransack alone has no such attribute.
    context 'with a custom field filter' do
      let!(:definition) do
        Spree::CustomFieldDefinition.create!(
          resource_type: 'Spree::Product',
          storefront_visible: true,
          field_type: 'Spree::CustomFields::ShortText',
          label: 'Title',
          searchable: true,
          namespace: 'custom',
          key: 'material'
        )
      end
      let(:target) { matching_products.first }
      let(:search_params) { { cf_custom_material_i_cont: 'wool' }.to_json }

      before { target.set_custom_field(definition, 'Wool-Blend') }

      it 'applies the custom field predicate' do
        expect(export.records_to_export).to contain_exactly(target)
      end
    end
  end

  describe 'CSV formula injection' do
    let(:export) { Spree::Exports::Customers.new(store: store, user: user, format: 'csv') }

    let!(:malicious_customer) do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: '=HYPERLINK("https://evil.example","Click")',
        last_name: '+1-555-EVIL',
        email: 'mallory@example.com'
      )
    end

    it 'prefixes cells starting with formula triggers when the export runs' do
      export.save!
      export.generate

      rows = ::CSV.parse(export.attachment.download)
      malicious_row = rows.find { |r| r[2] == 'mallory@example.com' }

      expect(malicious_row).not_to be_nil
      expect(malicious_row[0]).to eq('\'=HYPERLINK("https://evil.example","Click")')
      expect(malicious_row[1]).to eq("'+1-555-EVIL")
    end

    it 'prefixes a formula in a customer tag' do
      malicious_customer.update!(tag_list: ['=2+5+cmd|A1'])

      export.save!
      export.generate

      rows = CSV.parse(export.attachment.download)
      malicious_row = rows.find { |r| r[2] == 'mallory@example.com' }

      expect(malicious_row[16]).to eq("'=2+5+cmd|A1")
    end

    it 'prefixes a formula a shopper typed into a checkout custom field' do
      gift_message = Spree::CustomFieldDefinition.create!(
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Order',
        label: 'Order Notes',
        store: store,
        namespace: 'checkout',
        key: 'gift_message',
        storefront_writable: true
      )
      order = spree_orders(:placed)
      order.update!(storefront_custom_field_values: [{ key: 'checkout.gift_message', value: '=HYPERLINK("https://evil.example","Open")' }])

      order_export = Spree::Exports::Orders.new(store: store, user: user, format: 'csv')
      order_export.save!
      order_export.generate

      rows = CSV.parse(order_export.attachment.download, headers: true)
      cells = rows.filter_map { |row| row["custom_field.#{gift_message.full_key}"] }

      expect(cells).to all(eq('\'=HYPERLINK("https://evil.example","Open")'))
      expect(cells).not_to be_empty
    end
  end

  describe '#normalize_search_params' do
    let(:export) { Spree::Export.new(type: 'Spree::Exports::Products', user: spree_admin_users(:admin), format: 'csv') }

    context 'with nil search_params' do
      it 'does nothing' do
        export.search_params = nil
        expect { export.normalize_search_params }.not_to change(export, :search_params)
      end
    end

    context 'with empty search_params' do
      it 'does nothing' do
        export.search_params = ''
        expect { export.normalize_search_params }.not_to change(export, :search_params)
      end
    end

    context 'with valid JSON string' do
      let(:params) { { filters: { date: '2023-01-01' } }.to_json }

      it 'maintains the same content' do
        export.search_params = params
        export.normalize_search_params
        expect(JSON.parse(export.search_params)).to eq(JSON.parse(params))
      end
    end

    context 'with invalid JSON string' do
      it 'preserves the original string' do
        export.search_params = '{invalid: json'
        expect { export.normalize_search_params }.not_to raise_error
        expect(export.search_params).to eq('{invalid: json')
      end
    end

    context 'with Ruby hash input' do
      it 'converts to JSON string' do
        export.search_params = { key: 'value' }
        export.normalize_search_params
        expect(export.search_params).to eq('{"key":"value"}')
      end
    end

    context 'with pre-normalized params' do
      it 'does not double-process' do
        export.search_params = { date: Time.current }.to_json
        original = export.search_params.dup
        export.normalize_search_params
        expect(export.search_params).to eq(original)
      end
    end
  end
end
