require 'spec_helper'

RSpec.describe 'Store API company exemption certificates', type: :request do
  use_record_fixtures

  include_context 'API v3 Store authenticated'

  let(:company) { Spree::Company.create!(name: 'Acme', store: store) }
  let(:role) { company.admin_role }
  let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: role) }
  let(:reason) { store.tax_exemption_reasons.find_or_create_by!(code: 'RESALE') { |record| record.name = 'Resale' } }

  def body
    response.parsed_body
  end

  def path(node = company, id: nil, action: nil)
    ["/api/v3/store/companies/#{node.prefixed_id}/tax_exemption_certificates", id, action].compact.join('/')
  end

  def submit(node: company, with: headers, **attributes)
    post path(node), params: { certificate_number: 'TX-1', tax_exemption_reason_id: reason.prefixed_id, **attributes }, headers: with, as: :json
  end

  def certificate(node: company, **attributes)
    Spree::TaxExemptionCertificate.create!(
      company: node, certificate_number: 'TX-1', tax_exemption_reason: reason, submitted_by_customer: true, submitted_by: user, **attributes
    )
  end

  def stored_file(content = "%PDF-1.4\n%certificate\n", filename: 'certificate.pdf', service: Spree.private_storage_service_name, owner: store)
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new(content), filename: filename, service_name: service).tap do |blob|
      blob.update!(store_id: owner.id)
    end
  end

  def error_code
    body.dig('error', 'code')
  end

  describe 'sending one' do
    it 'waits for staff whatever the request claims' do
      submit(
        country_code: 'US', state_code: 'TX', issuing_authority: 'Texas Comptroller', expires_at: '2030-01-01T00:00:00Z',
        status: 'verified', verified_at: Time.current, verified_by_id: 1, metadata: { trusted: true }, submitted_by_customer: false
      )

      expect(response).to have_http_status(:created)
      expect(body).to include(
        'status' => 'pending', 'active' => false, 'withdrawable' => true, 'submitted_by_customer' => true,
        'country_code' => 'US', 'state_code' => 'TX', 'tax_exemption_reason_name' => 'Resale'
      )
      expect(body.keys).not_to include('metadata', 'verified_at')
      sent = company.tax_exemption_certificates.sole
      expect(sent.submitted_by).to eq(user)
      expect([sent.verified_at, sent.verified_by_id, sent.metadata.presence]).to eq([nil, nil, nil])
    end

    it 'reports what is wrong on its field' do
      submit(certificate_number: '')

      expect(response).to have_http_status(:unprocessable_content)
      expect(body.dig('error', 'details')).to have_key('certificate_number')

      submit(state_code: 'TX')
      expect(response).to have_http_status(:unprocessable_content)
      expect(body.dig('error', 'details')).to have_key('country_code')
    end

    it 'refuses a reason of another store and one the store retired' do
      foreign = create_store(name: 'Elsewhere', url: 'elsewhere.example.com').tax_exemption_reasons.create!(name: 'Theirs', code: 'THEIRS')
      submit(tax_exemption_reason_id: foreign.prefixed_id)
      expect(response).to have_http_status(:not_found)

      reason.update!(active: false)
      submit
      expect(response).to have_http_status(:unprocessable_content)
      expect(company.tax_exemption_certificates).to be_empty
    end

    it 'stops once the company has as many waiting as it may' do
      Spree::TaxExemptionCertificate::MAX_PENDING_SUBMISSIONS.times { |index| certificate(certificate_number: "TX-#{index}") }

      submit
      expect(error_code).to eq('tax_exemption_certificate_limit_reached')

      company.tax_exemption_certificates.first.update!(status: 'revoked')
      submit
      expect(response).to have_http_status(:created)
    end

    it 'counts the company, not the member, and only those who may send one' do
      counters = Hash.new(0)
      allow(Rails.cache).to receive(:increment) { |key, amount, **| counters[key] += amount }
      stub_const('Spree::TaxExemptionCertificate::MAX_PENDING_SUBMISSIONS', 100)
      membership.update!(role: company.roles.create!(name: 'Reader', permissions: %w[read_company_profile]))
      submit
      expect(counters.keys.grep(/submit/)).to be_empty

      membership.update!(role: company.admin_role)
      Spree::Api::Config[:rate_limit_tax_exemption_certificates].times { submit }
      expect(response).to have_http_status(:created)
      submit
      expect(response).to have_http_status(:too_many_requests)
      expect(response.headers['Retry-After']).to eq('3600')
    end
  end

  describe 'its document' do
    let(:file) { { filename: 'certificate.pdf', content_type: 'application/pdf', byte_size: 20, checksum: Digest::MD5.base64digest('x') } }

    it 'is uploaded to private storage, sent along and downloaded again' do
      post path(action: 'upload'), params: file, headers: headers, as: :json
      expect(response).to have_http_status(:created)
      blob = ActiveStorage::Blob.find_signed!(body['signed_id'])
      expect([blob.store_id, blob.service_name]).to eq([store.id, Spree.private_storage_service_name.to_s])

      submit(document_signed_id: stored_file.signed_id)
      expect(response).to have_http_status(:created)
      expect(body['document_filename']).to eq('certificate.pdf')

      get body['document_url'], headers: headers
      expect(response.body).to include('%certificate')
      expect(response.headers['Content-Disposition']).to start_with('attachment')
    end

    it 'refuses to prepare an upload of another type or over the limit' do
      [{ content_type: 'text/html' }, { byte_size: Spree::TaxExemptionCertificate::MAX_DOCUMENT_SIZE + 1 }].each do |change|
        expect { post path(action: 'upload'), params: file.merge(change), headers: headers, as: :json }.
          not_to change(ActiveStorage::Blob, :count)
        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    it 'is judged by its bytes, not by its name' do
      submit(document_signed_id: stored_file('<html><script>alert(1)</script></html>').signed_id)

      expect(response).to have_http_status(:unprocessable_content)
      expect(company.tax_exemption_certificates).to be_empty
    end

    it 'is never a file somebody else holds' do
      used = stored_file
      certificate(node: Spree::Company.create!(name: 'Other', store: store), document: used)
      public_file = stored_file(service: Spree.public_storage_service_name) if Spree.public_storage_service_name != Spree.private_storage_service_name
      foreign = stored_file(owner: create_store(name: 'Elsewhere', url: 'elsewhere.example.com'))

      [used.signed_id, public_file&.signed_id, foreign.signed_id, 'made-up'].compact.each do |signed_id|
        submit(document_signed_id: signed_id)
        expect(response).to have_http_status(:unprocessable_content)
        expect(body.dig('error', 'details')).to have_key('document_signed_id')
      end
      expect(company.tax_exemption_certificates).to be_empty
    end

    it 'is not shown or served when staff attached it' do
      theirs = certificate(submitted_by_customer: false, submitted_by: nil)
      theirs.document.attach(stored_file)

      get path(id: theirs.prefixed_id), headers: headers
      expect(body).to include('document_filename' => nil, 'document_url' => nil)
      get path(id: theirs.prefixed_id, action: 'download'), headers: headers
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'taking one back' do
    it 'removes it while it waits' do
      sent = certificate
      delete path(id: sent.prefixed_id), headers: headers

      expect(response).to have_http_status(:no_content)
      expect(Spree::TaxExemptionCertificate).not_to exist(sent.id)
    end

    it 'leaves one staff decided on or added' do
      kept = [certificate(status: 'verified'), certificate(status: 'revoked'), certificate(submitted_by_customer: false)]
      kept.each do |record|
        delete path(id: record.prefixed_id), headers: headers
        expect(error_code).to eq('tax_exemption_certificate_not_withdrawable')
      end
      expect(company.tax_exemption_certificates.count).to eq(3)
    end

    it 'offers no way to change one' do
      patch path(id: certificate.prefixed_id), params: { certificate_number: 'OTHER' }, headers: headers, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'reading them' do
    it 'tells whether each counts now' do
      certificate(certificate_number: 'VALID', status: 'verified')
      certificate(certificate_number: 'LAPSED', status: 'verified', expires_at: 1.day.ago)
      certificate(certificate_number: 'WAITING')

      get path, headers: headers

      expect(body['data'].to_h { |item| [item['certificate_number'], [item['active'], item['lapsed']]] }).
        to eq('VALID' => [true, false], 'LAPSED' => [false, true], 'WAITING' => [false, false])
    end
  end

  describe 'who may use it' do
    context 'with a role that only reads the profile' do
      let(:role) { company.roles.create!(name: 'Reader', permissions: %w[read_company_profile]) }

      it 'reads them, and neither sends, withdraws nor downloads' do
        sent = certificate(document: stored_file)

        get path, headers: headers
        expect(body['data'].size).to eq(1)

        submit
        expect(response).to have_http_status(:forbidden)
        post path(action: 'upload'), params: {}, headers: headers, as: :json
        expect(response).to have_http_status(:forbidden)
        delete path(id: sent.prefixed_id), headers: headers
        expect(response).to have_http_status(:forbidden)
        get path(id: sent.prefixed_id, action: 'download'), headers: headers
        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'with a role that has no profile permission' do
      let(:role) { company.roles.create!(name: 'Cart only', permissions: %w[write_company_carts]) }

      it 'refuses reading' do
        get path, headers: headers

        expect(response).to have_http_status(:forbidden)
      end
    end

    it 'hides another company, a former member\'s company, another store\'s and their certificates' do
      stranger = Spree::Company.create!(name: 'Other', store: store)
      theirs = certificate(node: stranger)
      get path(id: theirs.prefixed_id), headers: headers
      expect(response).to have_http_status(:not_found)
      delete path(id: theirs.prefixed_id), headers: headers
      expect(response).to have_http_status(:not_found)

      foreign = Spree::Company.create!(name: 'Foreign', store: create_store(name: 'Elsewhere', url: 'elsewhere.example.com'))
      membership.destroy!
      [stranger, company, foreign].each do |node|
        get path(node), headers: headers
        expect(response).to have_http_status(:not_found)
        submit(node: node)
        expect(response).to have_http_status(:not_found)
      end
    end

    it 'asks a guest to sign in' do
      get path, headers: api_key_headers
      expect(response).to have_http_status(:unauthorized)
      get '/api/v3/store/tax_exemption_reasons', headers: api_key_headers
      expect(response).to have_http_status(:unauthorized)
    end

    it 'keeps staff\'s filter from buyers' do
      get '/api/v3/store/companies', params: { q: { with_certificates_awaiting_review: true } }, headers: headers

      expect(body['data'].pluck('id')).to eq([company.prefixed_id])
    end
  end

  it 'answers for a division with those of its company, and refuses new ones there' do
    certificate
    division = Spree::Company.create!(name: 'Warehouse', store: store, kind: 'division', parent: company)
    subsidiary = Spree::Company.create!(name: 'Subsidiary', store: store, parent: company)

    get path(division), headers: headers
    expect(body['data'].size).to eq(1)
    submit(node: division)
    expect(error_code).to eq('company_not_legal_entity')
    post path(division, action: 'upload'), params: {}, headers: headers, as: :json
    expect(error_code).to eq('company_not_legal_entity')

    get path(subsidiary), headers: headers
    expect(body['data']).to be_empty
  end

  it 'keeps a division\'s own admin from the company\'s document and from withdrawing' do
    sent = certificate(document: stored_file)
    division = Spree::Company.create!(name: 'Warehouse', store: store, kind: 'division', parent: company)
    membership.destroy!
    Spree::CompanyMembership.create!(company: division, customer: user, role: division.admin_role)

    get path(division), headers: headers
    expect(body['data'].size).to eq(1)
    get path(division, id: sent.prefixed_id, action: 'download'), headers: headers
    expect(response).to have_http_status(:not_found)
    delete path(division, id: sent.prefixed_id), headers: headers
    expect(error_code).to eq('company_not_legal_entity')
    expect(Spree::TaxExemptionCertificate).to exist(sent.id)
  end

  it 'takes them from a pending or suspended company, not from a denied or closed one' do
    %w[pending suspended].each do |status|
      company.update_columns(status: status)
      submit
      expect(response).to have_http_status(:created), status
    end

    sent = certificate
    %w[denied closed].each do |status|
      company.update_columns(status: status)
      delete path(id: sent.prefixed_id), headers: headers
      expect(error_code).to eq('company_closed'), status
      submit
      expect(error_code).to eq('company_closed'), status
      get path, headers: headers
      expect(response).to have_http_status(:ok)
    end
  end

  describe 'its list' do
    let(:json_response) { response.parsed_body }

    before { 3.times { |index| certificate(certificate_number: "TX-#{index}", document: stored_file) } }

    it_behaves_like 'a list without N+1 queries' do
      subject { get path, headers: headers }
    end
  end

  describe 'the list of reasons' do
    let(:json_response) { response.parsed_body }

    before { 3.times { |index| store.tax_exemption_reasons.create!(name: "Reason #{index}", code: "R#{index}") } }

    it_behaves_like 'a list without N+1 queries' do
      subject { get '/api/v3/store/tax_exemption_reasons', headers: headers }
    end
  end

  it 'lists the reasons the store offers by name only, also where a sign-in is required' do
    store.tax_exemption_reasons.destroy_all
    reason
    store.tax_exemption_reasons.create!(name: 'Retired', code: 'OLD', active: false)
    store.default_channel.update!(preferred_storefront_access: 'login_required')

    get '/api/v3/store/tax_exemption_reasons', headers: headers

    expect(body['data']).to eq([{ 'id' => reason.prefixed_id, 'name' => 'Resale' }])
  end
end
