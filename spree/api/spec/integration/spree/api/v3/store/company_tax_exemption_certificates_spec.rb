# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Company Exemption Certificates API', type: :request, swagger_doc: 'api-reference/store.yaml' do
  use_record_fixtures

  include_context 'API v3 Store'

  let(:company) { Spree::Company.create!(store: store, name: 'Acme Industrial') }
  let(:role) { company.admin_role }
  let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: role) }
  let(:reason) { store.tax_exemption_reasons.find_or_create_by!(code: 'RESALE') { |record| record.name = 'Resale' } }
  let(:certificate) do
    company.tax_exemption_certificates.create!(
      certificate_number: 'TX-RESALE-0042', tax_exemption_reason: reason, issuing_authority: 'Texas Comptroller',
      country_code: 'US', state_code: 'TX', expires_at: Time.utc(2030, 1, 1), submitted_by_customer: true, submitted_by: user,
      document: { io: StringIO.new("%PDF-1.4\n%certificate\n"), filename: 'resale-certificate.pdf', content_type: 'application/pdf' }
    )
  end
  let(:'x-spree-api-key') { api_key.token }
  let(:Authorization) { "Bearer #{jwt_token}" }
  let(:company_id) { company.prefixed_id }

  path '/api/v3/store/tax_exemption_reasons' do
    get 'List tax exemption reasons' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        The reasons a company can give when it sends an exemption certificate, for signed-in
        customers. A reason the store retires leaves this list; certificates that record it keep it.
      DESC

      sdk_example 'tax-exemption-reasons/list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true

      response '200', 'reasons listed' do
        before { reason }

        schema SwaggerSchemaHelpers.list(SwaggerSchemaHelpers.ref('TaxExemptionReason'))

        run_test!
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/tax_exemption_certificates' do
    parameter name: :company_id, in: :path, type: :string, required: true

    get 'List company exemption certificates' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        The company's exemption certificates, those its members sent and those the store added.
        `active` tells whether one exempts orders now; the status alone does not, because an
        accepted certificate stops counting once it expires. A division answers with those of the
        company it belongs to. Needs the `read_company_profile` permission on the node.
      DESC

      sdk_example 'companies/tax-exemption-certificates-list'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      filter_parameters_for

      response '200', 'certificates listed' do
        before { certificate }

        schema SwaggerSchemaHelpers.paginated('TaxExemptionCertificate')

        run_test!
      end
    end

    post 'Send a company exemption certificate' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Sends a certificate to the store for review. It is always `pending` and exempts nothing
        until staff accept it. It can't be edited: withdraw it and send another. Needs the
        `write_company_profile` permission on the node.

        To add the document, upload it first and pass its `signed_id` as `document_signed_id`.

        A company may send certificates while it waits for approval or is suspended. Refused with
        `company_not_legal_entity` for a division, with `company_closed` for a denied or closed
        company, and with `tax_exemption_certificate_limit_reached` when five already wait for
        review. A company can send ten an hour; more answer `429`.
      DESC

      sdk_example 'companies/tax-exemption-certificates-create'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      response '201', 'certificate sent' do
        let(:body) do
          { certificate_number: 'TX-RESALE-0042', tax_exemption_reason_id: reason.prefixed_id, issuing_authority: 'Texas Comptroller',
            country_code: 'US', state_code: 'TX', expires_at: '2030-01-01T00:00:00Z' }
        end

        schema SwaggerSchemaHelpers.ref('TaxExemptionCertificate')

        run_test! { |response| expect(JSON.parse(response.body)['status']).to eq('pending') }
      end

      response '422', 'invalid certificate, or a node that takes none' do
        let(:body) { { certificate_number: '', tax_exemption_reason_id: reason.prefixed_id } }

        schema SwaggerSchemaHelpers.ref('ErrorResponse')

        run_test!
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/tax_exemption_certificates/upload' do
    parameter name: :company_id, in: :path, type: :string, required: true

    post 'Prepare a certificate document upload' do
      tags 'Companies'
      consumes 'application/json'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Prepares a private upload for a certificate's document. Send the file's metadata, `PUT` the
        bytes to `upload.url` with exactly `upload.headers`, then send the certificate with the
        returned `signed_id`. Takes a PDF, JPEG, PNG, HEIC or WebP file of up to 10 MB. Needs the
        `write_company_profile` permission on the node.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true
      request_body_for

      response '201', 'upload target created' do
        let(:body) do
          { filename: 'resale-certificate.pdf', content_type: 'application/pdf', byte_size: 48_210, checksum: Digest::MD5.base64digest('x') }
        end

        schema SwaggerSchemaHelpers.ref('FileUpload')

        run_test! { |response| expect(JSON.parse(response.body)['visibility']).to eq('private') }
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/tax_exemption_certificates/{id}' do
    parameter name: :company_id, in: :path, type: :string, required: true
    parameter name: :id, in: :path, type: :string, required: true

    let(:id) { certificate.prefixed_id }

    get 'Get a company exemption certificate' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description 'One certificate of the company. Needs the `read_company_profile` permission on the node.'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true

      response '200', 'certificate found' do
        schema SwaggerSchemaHelpers.ref('TaxExemptionCertificate')

        run_test!
      end
    end

    delete 'Withdraw a company exemption certificate' do
      tags 'Companies'
      produces 'application/json'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Takes back a certificate a member sent, with its document, while it waits for review.
        Refused with `tax_exemption_certificate_not_withdrawable` once staff decided on it, and for
        one the store added. `withdrawable` on the certificate tells which. Needs the
        `write_company_profile` permission on the node.
      DESC

      sdk_example 'companies/tax-exemption-certificates-withdraw'

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true

      response '204', 'certificate withdrawn' do
        run_test! { expect(company.tax_exemption_certificates.reload).to be_empty }
      end

      response '422', 'staff already decided' do
        before { certificate.update!(status: 'verified') }

        schema SwaggerSchemaHelpers.ref('ErrorResponse')

        run_test!
      end
    end
  end

  path '/api/v3/store/companies/{company_id}/tax_exemption_certificates/{id}/download' do
    parameter name: :company_id, in: :path, type: :string, required: true
    parameter name: :id, in: :path, type: :string, required: true

    let(:id) { certificate.prefixed_id }

    get 'Download a certificate document' do
      tags 'Companies'
      produces 'application/octet-stream'
      security [api_key: [], bearer_auth: []]
      description <<~DESC
        Streams the document a member sent with the certificate. This is its `document_url`. The
        form can carry signatures and personal details, so it needs `write_company_profile`:
        members who only read the company's details get a `403`. A file staff attached is not
        available here.
      DESC

      parameter name: 'x-spree-api-key', in: :header, type: :string, required: true
      parameter name: 'Authorization', in: :header, type: :string, required: true

      response '200', 'the file' do
        schema type: :string, format: :binary

        run_test! { |response| expect(response.body).to start_with('%PDF') }
      end

      response '403', 'a member who may only read the company details' do
        let(:role) { company.roles.create!(name: 'Reader', permissions: %w[read_company_profile]) }

        run_test!
      end
    end
  end
end
