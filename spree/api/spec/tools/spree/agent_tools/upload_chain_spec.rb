require 'spec_helper'

# A file the merchant hands over has to reach something. upload_file stores
# it; these are the tools that use the id it returns.
RSpec.describe 'agent tools that consume an upload' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }
  let(:context) do
    Spree::AgentTools::Context.new(store: store, user: admin,
                                   granted_scopes: %w[write_products read_products write_media write_customers],
                                   request_headers: agent_headers_for(admin))
  end

  def tool(name, ctx = context)
    Spree.admin_agent_tools.available_for(ctx).find { |candidate| candidate.tool_name == name }
  end

  # Text as text. A model emits every byte of its arguments, so base64 is
  # only asked for where the bytes are not text — said explicitly rather
  # than sniffed, since some binary happens to be valid UTF-8.
  def upload(filename, bytes, ctx = context)
    tool('upload_file', ctx).call(filename: filename, content: bytes)[:file_id]
  end

  def upload_binary(filename, bytes, ctx = context)
    tool('upload_file', ctx).
      call(filename: filename, content: Base64.strict_encode64(bytes), encoding: 'base64')[:file_id]
  end

  # One transparent pixel. A real PNG, because the type is read from bytes.
  def png
    Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8AAAwAB/AF+AaTqAAAAAElFTkSuQmCC')
  end

  describe 'media_create' do
    let(:product) { spree_products(:shirt) }

    it 'places an uploaded file in a product gallery' do
      result = tool('media_create').call(file_id: upload_binary('shot.png', png),
                                         product_id: product.prefixed_id, alt: 'Studio shot')

      expect(result[:error]).to be_nil
      expect(result[:media_type]).to eq('image')

      media = Spree::Media.find_by_prefix_id(result[:id])
      expect(media.viewable).to eq(product)
      expect(media.alt).to eq('Studio shot')
    end

    # A row with no owner is a library file: uploaded, not yet placed.
    it 'leaves it unplaced when no product is named' do
      result = tool('media_create').call(file_id: upload_binary('lib.png', png))

      expect(result[:error]).to be_nil
      expect(Spree::Media.find_by_prefix_id(result[:id]).viewable).to be_nil
    end

    it 'refuses a file id this store did not upload' do
      expect(tool('media_create').call(file_id: 'not-a-signed-id')[:error]).to include('upload_file')
    end

    it 'refuses a product in another store' do
      theirs = Spree::Product.create!(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: Spree::Store.create!(name: 'Other Store 1', url: 'other1.example.com', mail_from_address: 'no-reply@example.com',
                                    default_currency: 'USD', supported_currencies: 'USD,EUR,GBP', code: "other-#{SecureRandom.hex(4)}")
      )

      result = tool('media_create').call(file_id: upload_binary('x.png', png), product_id: theirs.prefixed_id)

      expect(result[:error]).to be_present
      expect(theirs.reload.media).to be_empty
    end

    it 'treats a product id as one path segment, never a route' do
      variant = Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product)

      result = tool('media_create').call(file_id: upload_binary('x.png', png),
                                         product_id: "#{product.prefixed_id}/variants/#{variant.prefixed_id}")

      expect(result[:error]).to be_present
      expect(variant.reload.images).to be_empty
    end

    it 'cannot smuggle a query string into another endpoint' do
      product.update!(status: 'active')

      result = tool('media_create').call(file_id: upload_binary('x.png', png),
                                         product_id: "bulk_status_update?ids=#{product.prefixed_id}&status=archived&x=")

      expect(result[:error]).to be_present
      expect(product.reload.status).to eq('active')
    end

    it 'is withheld from a caller who cannot write media' do
      no_media = Spree::AgentTools::Context.new(store: store, user: admin, granted_scopes: ['read_media'])

      expect(tool('media_create', no_media)).to be_nil
    end
  end

  describe 'create_import' do
    let(:csv) { "sku,name,price\nIMP-1,Imported,24.99\n" }

    # Reading the header row and proposing a mapping is the safe half of the
    # wizard: the merchant sees what the columns were taken to mean before any
    # row is written.
    it 'starts an import and proposes its mapping' do
      result = tool('create_import').call(resource: 'products', file_id: upload('products.csv', csv))

      expect(result[:error]).to be_nil
      expect(result[:status]).to eq('mapping')

      import = Spree::Import.find_by_prefix_id(result[:id])
      expect(import.csv_headers).to eq(%w[sku name price])
      expect(import.mappings).to be_present
    end

    it 'writes no records until the mapping is confirmed' do
      expect { tool('create_import').call(resource: 'products', file_id: upload('products.csv', csv)) }.
        not_to change(Spree::Product, :count)
    end

    # The permission is the write scope of what is being imported, computed
    # per call — a class-level key could not say that, which is why the
    # resource reached the map read-only.
    it 'refuses a kind the grant does not cover' do
      file = upload('products.csv', csv)
      narrowed = Spree::AgentTools::Context.new(store: store, user: admin,
                                                granted_scopes: %w[write_customers write_products])

      # write_products is held, so the tool is offered; write_customers alone
      # is what a customers import would need, and products is refused for a
      # grant that carries neither.
      only_customers = Spree::AgentTools::Context.new(store: store, user: admin,
                                                      granted_scopes: ['write_customers'])

      expect(tool('create_import', narrowed).call(resource: 'products', file_id: file)[:ok]).to be(true)
      expect(tool('create_import', only_customers).call(resource: 'products', file_id: file)[:error]).
        to include('permission to import products')
    end

    it 'names the kinds it can import when given one it cannot' do
      result = tool('create_import').call(resource: 'widgets', file_id: upload('products.csv', csv))

      expect(result[:error]).to include('widgets')
      expect(result[:available]).to include('products', 'customers')
    end

    it 'says so when the file is not CSV at all' do
      result = tool('create_import').call(resource: 'products', file_id: upload_binary('shot.png', png))

      expect(result[:error]).to be_present
      expect(result[:ok]).to be_nil
    end
  end
end
