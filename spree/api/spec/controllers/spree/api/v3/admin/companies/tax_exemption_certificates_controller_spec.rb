require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Companies::TaxExemptionCertificatesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Admin authenticated'

  let!(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
  let!(:resale) { Spree::TaxExemptionReason.create!(store: store, code: 'RESALE', name: 'Resale') }
  let(:germany) { Spree::Country.by_iso('DE') }

  before { request.headers.merge!(headers) }
  after { Spree.hooks.clear! }

  def pdf_blob
    ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new('%PDF-1.4 certificate'),
      filename: 'resale.pdf',
      content_type: 'application/pdf'
    )
  end

  describe 'GET #index' do
    it 'lists the company certificates with whether each counts' do
      Spree::TaxExemptionCertificate.create!(
        status: 'verified',
        verified_at: Time.current,
        company: company,
        certificate_number: 'DE-1',
        tax_exemption_reason: resale,
        country_code: germany&.iso
      )

      get :index, params: { company_id: company.prefixed_id, expand: 'tax_exemption_reason' }, as: :json

      expect(response).to have_http_status(:ok)
      row = json_response['data'].first
      expect(row['id']).to start_with('cert_')
      expect(row['tax_exemption_reason_id']).to eq(resale.prefixed_id)
      expect(row['tax_exemption_reason']).to include('name' => 'Resale', 'code' => 'RESALE')
      expect(row['certificate_number']).to eq('DE-1')
      expect(row['status']).to eq('verified')
      expect(row['country_code']).to eq('DE')
      expect(row['active']).to be(true)
      expect(row['can_be_deleted']).to be(false)
    end

    it 'sorts by every field given, each in its own direction' do
      [['STAFF', 'pending', false], ['ACCEPTED', 'verified', true], ['WAITING', 'pending', true]].each do |number, status, sent|
        Spree::TaxExemptionCertificate.create!(
          company: company, certificate_number: number, status: status, submitted_by_customer: sent, tax_exemption_reason: resale
        )
      end

      get :index, params: { company_id: company.prefixed_id, sort: '-submitted_by_customer,status' }, as: :json

      expect(json_response['data'].pluck('certificate_number')).to eq(%w[WAITING ACCEPTED STAFF])
    end

    # The status alone cannot answer this — a verified certificate stops
    # counting once its date passes.
    it 'reports a lapsed certificate as inactive' do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-2',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        expires_at: 1.day.ago,
        company: company
      )

      get :index, params: { company_id: company.prefixed_id }, as: :json

      row = json_response['data'].first
      expect(row['status']).to eq('verified')
      expect(row['lapsed']).to be(true)
      expect(row['active']).to be(false)
    end

    it '404s under another store company' do
      get :index, params: { company_id: Spree::Company.create!(
        name: 'Acme Corp 2',
        store: spree_stores(:other)
      ).prefixed_id }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST #create' do
    it 'records a certificate awaiting verification' do
      post :create, params: {
        company_id: company.prefixed_id,
        certificate_number: 'DE-RESALE-7',
        tax_exemption_reason_id: resale.prefixed_id,
        country_code: germany.iso
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['status']).to eq('pending')
      expect(json_response['country_code']).to eq('DE')
      expect(company.tax_exemption_certificates.sole.country_code).to eq(germany.iso)
    end

    it 'refuses a reason the store has retired' do
      resale.update!(active: false)

      post :create, params: {
        company_id: company.prefixed_id,
        certificate_number: 'DE-RESALE-9',
        tax_exemption_reason_id: resale.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response.dig('error', 'details', 'tax_exemption_reason')).to be_present
    end

    it "404s on another store's reason" do
      post :create, params: {
        company_id: company.prefixed_id,
        certificate_number: 'DE-RESALE-9',
        tax_exemption_reason_id: Spree::TaxExemptionReason.create!(
          name: 'Tax Exemption Reason 2',
          code: 'REASON_2',
          store: spree_stores(:other)
        ).prefixed_id
      }, as: :json

      expect(response).to have_http_status(:not_found)
    end

    # A division's purchases read exemption through the legal entity; the
    # division itself holds no certificates.
    it 'refuses a certificate on a division node' do
      division = Spree::Company.create!(name: 'Acme Corp 3', store: store, kind: 'division', parent: company)

      post :create, params: {
        company_id: division.prefixed_id,
        certificate_number: 'DE-RESALE-8',
        tax_exemption_reason_id: resale.prefixed_id
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'attaches an uploaded document' do
      post :create, params: {
        company_id: company.prefixed_id,
        certificate_number: 'DE-1', tax_exemption_reason_id: resale.prefixed_id,
        document_signed_id: pdf_blob.signed_id
      }, as: :json

      expect(response).to have_http_status(:created)
      expect(json_response['document_filename']).to eq('resale.pdf')
      expect(company.tax_exemption_certificates.sole.document).to be_attached
    end

    it 'reports a document stored with the wrong visibility under the field it was sent as' do
      public_blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new('%PDF-1.4'), filename: 'resale.pdf',
                                                           content_type: 'application/pdf', service_name: 'local')

      post :create, params: {
        company_id: company.prefixed_id,
        certificate_number: 'DE-1', tax_exemption_reason_id: resale.prefixed_id,
        document_signed_id: public_blob.signed_id
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json_response['error']['details']).to have_key('document_signed_id')
    end

    # The URL has to be our own streaming endpoint, not a storage link — that is
    # what makes admin credentials apply to every read of a confidential document.
    it 'points the document at the download endpoint' do
      post :create, params: {
        company_id: company.prefixed_id,
        certificate_number: 'DE-1', tax_exemption_reason_id: resale.prefixed_id,
        document_signed_id: pdf_blob.signed_id
      }, as: :json

      certificate = company.tax_exemption_certificates.sole
      expect(json_response['document_url']).to eq(
        "/api/v3/admin/companies/#{company.prefixed_id}/tax_exemption_certificates/#{certificate.prefixed_id}/download"
      )
      expect(json_response['document_url']).not_to include('rails/active_storage')
    end

    it 'reports no document url when nothing is attached' do
      post :create, params: {
        company_id: company.prefixed_id, certificate_number: 'DE-2', tax_exemption_reason_id: resale.prefixed_id
      }, as: :json

      expect(json_response['document_url']).to be_nil
      expect(json_response['document_filename']).to be_nil
    end

    it 'rejects a tampered signed id with a validation error' do
      post :create, params: {
        company_id: company.prefixed_id,
        certificate_number: 'DE-1', tax_exemption_reason_id: resale.prefixed_id,
        document_signed_id: 'not-a-real-signed-id'
      }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it 'requires a certificate number and a reason' do
      post :create, params: { company_id: company.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  # Members can open the document of a certificate they sent.
  it 'keeps staff from putting another document on a certificate a member sent' do
    sent = company.tax_exemption_certificates.create!(certificate_number: 'TX-1', tax_exemption_reason: resale, submitted_by_customer: true)

    patch :update, params: { company_id: company.prefixed_id, id: sent.prefixed_id, document_signed_id: pdf_blob.signed_id }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(sent.reload.document).not_to be_attached

    unrelated = { issuing_authority: 'Comptroller', document_signed_id: nil }
    patch :update, params: { company_id: company.prefixed_id, id: sent.prefixed_id, **unrelated }, as: :json
    expect(response).to have_http_status(:ok)
  end

  describe 'PATCH #verify' do
    let!(:certificate) do
      Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-3',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company
      )
    end

    it 'accepts the certificate and records who did' do
      patch :verify, params: { company_id: company.prefixed_id, id: certificate.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json_response['status']).to eq('verified')
      expect(certificate.reload.verified_at).to be_present
    end

    it 'refuses one that is not awaiting a decision' do
      certificate.update!(status: 'revoked')

      patch :verify, params: { company_id: company.prefixed_id, id: certificate.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(certificate.reload).to be_revoked
    end

    it 'reports a handler veto as a validation failure' do
      Spree.hooks.register('tax_exemption_certificates.verify.validate') { |flow| flow.reject!('registry down') }

      patch :verify, params: { company_id: company.prefixed_id, id: certificate.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(certificate.reload).to be_pending
    end
  end

  describe 'PATCH #revoke' do
    it 'withdraws a verified certificate' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-4',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company
      )

      patch :revoke, params: { company_id: company.prefixed_id, id: certificate.prefixed_id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(certificate.reload).to be_revoked
    end
  end

  describe 'DELETE #destroy' do
    it 'removes one still awaiting a decision' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-5',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company
      )

      delete :destroy, params: { company_id: company.prefixed_id, id: certificate.prefixed_id }, as: :json

      expect(response).to have_http_status(:no_content)
    end

    it 'refuses a verified one — revoke instead' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-6',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        status: 'verified',
        verified_at: Time.current,
        company: company
      )

      delete :destroy, params: { company_id: company.prefixed_id, id: certificate.prefixed_id }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(certificate.reload).to be_verified
    end
  end

  describe 'GET #download' do
    it 'streams the document rather than redirecting to storage' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-7',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company
      )
      certificate.document.attach(pdf_blob.signed_id)

      get :download, params: { company_id: company.prefixed_id, id: certificate.prefixed_id }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include('certificate')
    end

    it 'reports a certificate with nothing attached' do
      certificate = Spree::TaxExemptionCertificate.create!(
        certificate_number: 'CERT-8',
        tax_exemption_reason: Spree::TaxExemptionReason.find_or_create_by!(store: @default_store, code: 'RESALE', name: 'Resale'),
        company: company
      )

      get :download, params: { company_id: company.prefixed_id, id: certificate.prefixed_id }

      expect(response).to have_http_status(:unprocessable_content)
    end
  end
end
