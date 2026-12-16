# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Admin Imports API', type: :request, swagger_doc: 'api-reference/admin.yaml' do
  include_context 'API v3 Admin'

  let(:Authorization) { "Bearer #{admin_jwt_token}" }

  let!(:product_import) { create(:product_import, store: store, user: admin_user) }

  def csv_blob(content)
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new(content),
      filename: 'import.csv',
      content_type: 'text/csv'
    )
  end

  path '/api/v3/admin/imports' do
    get 'List imports' do
      tags 'Imports'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns CSV imports queued or completed for the current store.'
      admin_scope_note 'the write scope of the imported resource — `write_products` for product imports, `write_customers` for customer imports, etc.'

      admin_sdk_example 'imports/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'imports found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data']).to be_an(Array)
          expect(data['data'].pluck('id')).to include(product_import.prefixed_id)
        end
      end
    end

    post 'Create an import' do
      tags 'Imports'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~MD
        Queues a CSV import. Upload the file first via `POST /api/v3/admin/files`
        and pass the returned `signed_id` as `attachment_signed_id`. On success the import is in the
        `mapping` state and the response carries the mapping payload: `schema_fields`
        (the canonical columns for the type), `csv_headers`, a `sample_row`, and the
        auto-assigned `mappings`.

        Adjust mappings if needed, then call `PATCH /admin/imports/{id}/complete_mapping`
        to start processing. Poll `GET /admin/imports/{id}` while `status` is
        `completed_mapping`/`processing`; terminal statuses are `completed` and `failed`.
      MD
      admin_scope_note 'the write scope of the imported resource — `write_products` for product imports, `write_customers` for customer imports, etc.'

      admin_sdk_example 'imports/create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      request_body_for

      response '201', 'import created in mapping state' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) do
          {
            type: 'products',
            attachment_signed_id: csv_blob("slug,sku,name,price\nwidget,W-1,Widget,10.00\n").signed_id
          }
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['type']).to eq('products')
          expect(data['status']).to eq('mapping')
          expect(data['csv_headers']).to eq(%w[slug sku name price])
          expect(data['mappings']).to be_an(Array)
        end
      end

      response '422', 'unknown import type' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { { type: 'Spree::Unknown', attachment_signed_id: csv_blob("slug\nx\n").signed_id } }

        run_test!
      end
    end
  end

  path '/api/v3/admin/imports/template' do
    get 'Download an import template' do
      tags 'Imports'
      produces 'text/csv'
      security [api_key: [], bearer_auth: []]
      description 'Returns a CSV header row for the given import type, including the ' \
                  'custom field columns available for the model.'
      admin_scope_note 'the write scope of the imported resource — `write_products` for product imports, `write_customers` for customer imports, etc.'

      admin_sdk_example 'imports/template'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :type, in: :query, type: :string, required: true,
                description: 'Registered import type, e.g. products.'

      response '200', 'CSV template' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:type) { 'products' }

        schema type: :string, format: :binary

        run_test! do |response|
          expect(response.content_type).to include('text/csv')
          expect(response.body).to start_with('slug,sku,name,price')
        end
      end
    end
  end

  path '/api/v3/admin/imports/example' do
    get 'Download an example import file' do
      tags 'Imports'
      security [api_key: [], bearer_auth: []]
      description 'Redirects to a populated example CSV for the given import type — the same ' \
                  'sample data `rake spree:load_sample_data` uses, pinned to the installed ' \
                  'Spree version. Returns 404 for a type that ships no example file.'
      admin_scope_note 'the write scope of the imported resource — `write_products` for product imports, `write_customers` for customer imports, etc.'

      admin_sdk_example 'imports/example'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :type, in: :query, type: :string, required: true,
                description: 'Registered import type, e.g. products.'

      response '302', 'Redirect to the example CSV' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:type) { 'products' }

        run_test! do |response|
          expect(response.headers['Location']).to include('sample_data/products.csv')
        end
      end
    end
  end

  path '/api/v3/admin/imports/{id}' do
    let(:id) { product_import.prefixed_id }

    get 'Show an import' do
      tags 'Imports'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Returns import status and row counters. The admin dashboard polls this ' \
                  'endpoint while `status` is `completed_mapping` or `processing`; ' \
                  '`rows_count`, `completed_rows_count` and `failed_rows_count` drive the ' \
                  'progress bar. The mapping payload (`csv_headers`, `sample_row`) is only ' \
                  'present while `status` is `mapping`.'
      admin_scope_note 'the write scope of the imported resource — `write_products` for product imports, `write_customers` for customer imports, etc.'

      admin_sdk_example 'imports/get'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '200', 'import found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['id']).to eq(product_import.prefixed_id)
          expect(data).to include('rows_count', 'completed_rows_count', 'failed_rows_count')
        end
      end
    end

    delete 'Delete an import' do
      tags 'Imports'
      security [api_key: [], bearer_auth: []]
      description 'Removes the import, its rows and the uploaded file. Returns 422 while ' \
                  'the import is being processed.'
      admin_scope_note 'the write scope of the imported resource — `write_products` for product imports, `write_customers` for customer imports, etc.'

      admin_sdk_example 'imports/delete'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '204', 'import deleted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test!
      end

      response '422', 'import still has orders' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:orders_import) { create(:orders_import, store: store, user: admin_user, status: :completed) }
        let(:id) { orders_import.prefixed_id }

        before { create_imported_order(variant: create(:variant, sku: 'API-KEEP'), store: store, import: orders_import) }

        run_test! do |response|
          expect(JSON.parse(response.body)['error']['message']).to include('Revert it first')
        end
      end
    end
  end

  path '/api/v3/admin/imports/{id}/download' do
    let(:id) { product_import.prefixed_id }

    get 'Download the originally uploaded file' do
      tags 'Imports'
      produces 'text/csv'
      security [api_key: [], bearer_auth: []]
      description 'Streams the CSV exactly as it was uploaded — the audit trail for what was ' \
                  'imported. JWT/API-key protected; SPA clients fetch it with the Authorization ' \
                  'header and trigger the browser download via a Blob URL.'
      admin_scope_note 'the write scope of the imported resource — `write_products` for product imports, `write_customers` for customer imports, etc.'

      admin_sdk_example 'imports/download'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '200', 'CSV file' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        schema type: :string, format: :binary

        run_test! do |response|
          expect(response.content_type).to include('text/csv')
          expect(response.headers['Content-Disposition']).to include('attachment')
        end
      end
    end
  end

  path '/api/v3/admin/imports/{id}/complete_mapping' do
    let(:import_in_mapping) do
      create(:product_import, store: store, user: admin_user).tap { |imp| Spree.import_start_mapping_workflow.call(import: imp) }
    end
    let(:id) { import_in_mapping.prefixed_id }

    patch 'Complete mapping and start processing' do
      tags 'Imports'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~MD
        Applies the submitted column mappings, then starts row processing. Omit `mappings`
        to accept the auto-assigned ones from the create response. Returns 422 when a
        required schema field is left unmapped (`details.missing_required_fields`) or a
        file column is assigned twice.
      MD
      admin_scope_note 'the write scope of the imported resource — `write_products` for product imports, `write_customers` for customer imports, etc.'

      admin_sdk_example 'imports/complete-mapping'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true
      request_body_for(required: false)

      response '200', 'mapping completed, processing queued' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:body) { {} }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('completed_mapping')
        end
      end

      context 'with an orders import' do
        let(:import_in_mapping) do
          csv = "number,placed_at,item_name,item_quantity,item_price,payment_gateway\n1001,2024-01-01,Mug,1,10,stripe\n"
          create(:orders_import, store: store, user: admin_user).tap do |imp|
            imp.attachment.attach(io: StringIO.new(csv), filename: 'orders.csv', content_type: 'text/csv')
            Spree.import_start_mapping_workflow.call(import: imp)
          end
        end

        response '200', 'payment providers mapped, processing queued' do
          let(:'x-spree-api-key') { secret_api_key.plaintext_token }
          let(:payment_method) { create(:check_payment_method, store: store) }
          let(:body) { { payment_gateways: { 'stripe' => payment_method.prefixed_id } } }

          run_test! do |response|
            data = JSON.parse(response.body)
            expect(data['status']).to eq('completed_mapping')
            expect(data['payment_gateways']).to eq('stripe' => payment_method.prefixed_id)
          end
        end

        response '422', 'payment providers not decided' do
          let(:'x-spree-api-key') { secret_api_key.plaintext_token }
          let(:body) { { payment_gateways: {} } }

          run_test! do |response|
            expect(JSON.parse(response.body)['error']['details']['unmapped_payment_gateways']).to eq(['stripe'])
          end
        end
      end
    end
  end

  path '/api/v3/admin/imports/{id}/retry_failed_rows' do
    let(:completed_import) do
      create(:product_import, store: store, user: admin_user).tap do |imp|
        imp.update_columns(status: 'completed')
        create(:import_row, import: imp, row_number: 1, status: 'failed', validation_errors: 'boom')
      end
    end
    let(:id) { completed_import.prefixed_id }

    patch 'Retry failed rows' do
      tags 'Imports'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Re-processes the rows that failed. The import re-enters `processing`; ' \
                  'poll `GET /admin/imports/{id}` until it completes again. Returns 422 ' \
                  'when the import is not `completed` or has no failed rows.'
      admin_scope_note 'the write scope of the imported resource — `write_products` for product imports, `write_customers` for customer imports, etc.'

      admin_sdk_example 'imports/retry-failed-rows'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '200', 'retry queued' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('processing')
        end
      end
    end
  end

  path '/api/v3/admin/imports/{id}/revert' do
    let(:orders_import) { create(:orders_import, store: store, user: admin_user, status: :completed, preferred_inline: true) }
    let(:id) { orders_import.prefixed_id }

    post 'Revert an import' do
      tags 'Imports'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~MD
        Deletes what a completed import of orders, gift cards or saved cards created. The import
        moves to `reverting`, then `reverted`; poll `GET /admin/imports/{id}` until it does. A
        record changed in Spree since the import wrote it is kept and listed in `revert_kept`.
        Once no order it imported remains, the import can be deleted, and its file imported again.
        Returns 422 for another import type, or an import that is not `completed`.
      MD
      admin_scope_note 'the write scope of the imported resource — `write_orders` for order imports, etc.'

      admin_sdk_example 'imports/revert'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :id, in: :path, type: :string, required: true

      response '200', 'import reverted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let!(:order) do
          create_imported_order(variant: create(:variant, sku: 'API-REVERT'), store: store, import: orders_import).tap do |imported|
            create(:import_row, import: orders_import, row_number: 1, status: 'completed', item: imported, data: '{}')
          end
        end

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['status']).to eq('reverted')
          expect(data['revert_kept']).to eq([])
          expect(Spree::Order.exists?(order.id)).to be(false)
        end
      end

      response '422', 'import type cannot be reverted' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:id) { product_import.tap { |imp| imp.update_columns(status: 'completed') }.prefixed_id }

        run_test!
      end
    end
  end

  path '/api/v3/admin/imports/{import_id}/rows' do
    let(:import_id) { product_import.prefixed_id }

    before do
      create(:import_row, import: product_import, row_number: 1, status: 'completed')
      create(:import_row, import: product_import, row_number: 2, status: 'failed', validation_errors: 'boom')
    end

    get 'List import rows' do
      tags 'Imports'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'Paginated rows of an import — the failure report. Filter with ' \
                  '`q[status_eq]=failed` to list only rows that could not be imported; ' \
                  'each row carries the raw CSV `data` and its `validation_errors`.'
      admin_scope_note 'the write scope of the imported resource — `write_products` for product imports, `write_customers` for customer imports, etc.'

      admin_sdk_example 'imports/rows-list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: :Authorization, in: :header, type: :string, required: true
      parameter name: :import_id, in: :path, type: :string, required: true
      filter_parameters_for

      response '200', 'rows found' do
        let(:'x-spree-api-key') { secret_api_key.plaintext_token }
        let(:q) { { status_eq: 'failed' } }

        run_test! do |response|
          data = JSON.parse(response.body)
          expect(data['data'].size).to eq(1)
          expect(data['data'].first['validation_errors']).to eq('boom')
        end
      end
    end
  end
end
