require 'spec_helper'

RSpec.describe 'Store API company tax numbers', type: :request do
  use_record_fixtures

  include_context 'API v3 Store authenticated'

  let(:company) { Spree::Company.create!(name: 'Acme', store: store) }
  let(:role) { company.admin_role }
  let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user, role: role) }

  def body
    response.parsed_body
  end

  def path(node = company, list: false)
    "/api/v3/store/companies/#{node.prefixed_id}/tax_identifier#{'s' if list}"
  end

  def set_number(value, node: company, kind: 'eu_vat', with: headers)
    put path(node), params: { kind: kind, value: value }, headers: with, as: :json
  end

  it 'is upserted, listed, read back and removed' do
    set_number(eu_vat_number(0).downcase)
    expect(response).to have_http_status(:created)
    expect(body).to eq('id' => company.tax_identifiers.sole.prefixed_id, 'kind' => 'eu_vat', 'value' => eu_vat_number(0))

    set_number(eu_vat_number(1))
    expect(response).to have_http_status(:ok)

    set_number('GB123456789', kind: 'gb_vat')
    get path(list: true), headers: headers
    expect(body['data'].pluck('value')).to eq([eu_vat_number(1), 'GB123456789'])

    delete path, params: { kind: 'eu_vat' }, headers: headers, as: :json
    expect(response).to have_http_status(:no_content)

    get path, params: { kind: 'eu_vat' }, headers: headers
    expect(response).to have_http_status(:not_found)
  end

  it 'reports a malformed number on its field' do
    set_number('nonsense')

    expect(response).to have_http_status(:unprocessable_content)
    expect(body.dig('error', 'details')).to have_key('value')
  end

  it 'needs a kind' do
    put path, params: { value: eu_vat_number(0) }, headers: headers, as: :json

    expect(body.dig('error', 'code')).to eq('parameter_missing')
  end

  it 'drops the verdict and tells staff who changed a verified number' do
    number = company.tax_identifiers.create!(kind: 'eu_vat', value: eu_vat_number(0), validation_status: 'verified', validated_at: Time.current)

    set_number(eu_vat_number(1))
    number.reload
    expect([number.validation_status, number.validated_at]).to eq([nil, nil])
    expect(number.customer_changed_at).to be_present

    number.update!(value: eu_vat_number(2))
    expect(number.reload.customer_changed_at).to be_nil
  end

  it 'leaves a number sent again unchanged' do
    number = company.tax_identifiers.create!(kind: 'eu_vat', value: eu_vat_number(0), validation_status: 'verified')

    set_number(eu_vat_number(0))

    number.reload
    expect([number.validation_status, number.customer_changed_at]).to eq(['verified', nil])
  end

  describe 'who may use it' do
    context 'with a role that only reads the profile' do
      let(:role) { company.roles.create!(name: 'Reader', permissions: %w[read_company_profile]) }

      it 'reads and does not change' do
        company.tax_identifiers.create!(kind: 'gb_vat', value: 'GB1')

        get path(list: true), headers: headers
        expect(body['data'].size).to eq(1)

        set_number(eu_vat_number(0))
        expect(response).to have_http_status(:forbidden)
        delete path, params: { kind: 'gb_vat' }, headers: headers, as: :json
        expect(response).to have_http_status(:forbidden)
      end
    end

    context 'with a role that has no profile permission' do
      let(:role) { company.roles.create!(name: 'Cart only', permissions: %w[write_company_carts]) }

      it 'refuses reading' do
        get path(list: true), headers: headers

        expect(response).to have_http_status(:forbidden)
      end
    end

    it 'hides another company, a former member\'s company and another store\'s' do
      stranger = Spree::Company.create!(name: 'Other', store: store)
      stranger.tax_identifiers.create!(kind: 'gb_vat', value: 'GB1')
      foreign = Spree::Company.create!(name: 'Foreign', store: create_store(name: 'Elsewhere', url: 'elsewhere.example.com'))
      membership.destroy!

      [stranger, company, foreign].each do |node|
        get path(node, list: true), headers: headers
        expect(response).to have_http_status(:not_found)
        set_number(eu_vat_number(0), node: node)
        expect(response).to have_http_status(:not_found)
      end
    end

    it 'asks a guest to sign in' do
      get path(list: true), headers: api_key_headers

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'a division' do
    let(:division) { Spree::Company.create!(name: 'Warehouse', store: store, kind: 'division', parent: company) }

    it 'answers with the numbers of its company and refuses changes' do
      company.tax_identifiers.create!(kind: 'gb_vat', value: 'GB1')

      get path(division, list: true), headers: headers
      expect(body['data'].pluck('value')).to eq(['GB1'])

      set_number(eu_vat_number(0), node: division)
      expect(response).to have_http_status(:unprocessable_content)
      expect(body.dig('error', 'code')).to eq('company_not_legal_entity')
    end

    it 'never borrows a parent company\'s number for a subsidiary' do
      company.tax_identifiers.create!(kind: 'gb_vat', value: 'GB1')
      subsidiary = Spree::Company.create!(name: 'Subsidiary', store: store, parent: company)

      get path(subsidiary, list: true), headers: headers

      expect(body['data']).to be_empty
    end
  end

  describe 'a company that is not active' do
    it 'may change its numbers while pending or suspended' do
      %w[pending suspended].each_with_index do |status, index|
        company.update_columns(status: status)
        set_number(eu_vat_number(index))
        expect(response).to have_http_status(:success), status
      end
    end

    it 'may only read them once denied or closed' do
      %w[denied closed].each do |status|
        company.update_columns(status: status)
        set_number(eu_vat_number(0))
        expect(body.dig('error', 'code')).to eq('company_closed'), status
        get path(list: true), headers: headers
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe 'GET /api/v3/store/tax_identifier_kinds' do
    it 'names the built-in kinds and those an extension checks, also for guests of a store that asks to sign in' do
      stub_const('NzGstValidator', Class.new(Spree::TaxIdentifiers::Validator::Base))
      validators = Spree.tax_identifier_validators.to_h.merge('nz_gst' => 'NzGstValidator')
      allow(Spree).to receive(:tax_identifier_validators).and_return(validators)
      store.default_channel.update!(preferred_storefront_access: 'login_required')

      get '/api/v3/store/tax_identifier_kinds', headers: api_key_headers

      expect(response).to have_http_status(:ok)
      expect(body['data']).to include({ 'kind' => 'eu_vat', 'name' => 'EU VAT' }, { 'kind' => 'nz_gst', 'name' => 'Nz gst' })
    end
  end

  describe 'an open cart of the company' do
    let(:cart) { spree_carts(:filled).tap { |cart| cart.update!(customer: user) } }
    let(:payment_method) { Spree::Gateway::Bogus.create!(name: 'Card') }
    let(:number) { company.tax_identifiers.sole.value }

    before do
      company.tax_identifiers.create!(kind: 'eu_vat', value: eu_vat_number(0))
      cart.recalculate_totals!
      # Stands in for an engine that charges by the number: the second one costs 7 more.
      allow_any_instance_of(Spree::TaxProvider::Internal).to receive(:estimate) do |_provider, owner, tax_identifier:, **|
        owner.tax_lines.delete_all
        next unless tax_identifier&.value == eu_vat_number(1)

        owner.tax_lines.create!(line_item: owner.line_items.first, amount: 7, rate: 0.07, included: false, label: 'VAT', provider_id: 'internal')
      end
      cart.recalculate_totals!
    end

    def ask_for_payment
      post "/api/v3/store/carts/#{cart.prefixed_id}/payment_sessions",
           params: { payment_method_id: payment_method.prefixed_id }, headers: headers, as: :json
    end

    it 'is taxed with the new number before payment, once the buyer has seen the total' do
      total = cart.total
      set_number(eu_vat_number(1))

      ask_for_payment
      expect(response).to have_http_status(:unprocessable_content)
      expect(body.dig('error', 'code')).to eq('cart_changed')
      expect(cart.reload.total).to eq(total + 7)

      ask_for_payment
      expect(response).to have_http_status(:created)
      expect(BigDecimal(body['amount'])).to eq(total + 7)
    end

    it 'keeps the number it was paid with when it changes during the payment' do
      total = cart.total
      ask_for_payment
      expect(response).to have_http_status(:created)

      set_number(eu_vat_number(1))
      cart.payment_sessions.sole.update_columns(status: 'completed')
      paid = Spree::Cart.find(cart.id)
      paid.recalculate_totals!

      used = paid.resolved_tax_identifier
      expect([used.value, used.source]).to eq([eu_vat_number(0), 'company'])
      expect(paid.total).to eq(total)
    end

    it 'records the number the amount was taxed with when it changes while the gateway answers' do
      changed = eu_vat_number(1)
      allow_any_instance_of(Spree::PaymentSessions::Bogus).to receive(:save).and_wrap_original do |original, *arguments, **options|
        Spree::TaxIdentifier.find_by!(owner: company).update!(value: changed)
        original.call(*arguments, **options)
      end

      ask_for_payment

      expect(response).to have_http_status(:created)
      expect(cart.payment_sessions.sole.tax_identifier_snapshot['value']).to eq(eu_vat_number(0))
    end

    it 'keeps the recorded number while an updated payment keeps its amount' do
      ask_for_payment
      session = cart.payment_sessions.sole
      set_number(eu_vat_number(1))
      update = lambda { |params|
        patch "/api/v3/store/carts/#{cart.prefixed_id}/payment_sessions/#{session.prefixed_id}", params: params, headers: headers, as: :json
      }

      update.call({})
      expect(body.dig('error', 'code')).to eq('cart_changed')
      update.call({})
      expect(response).to have_http_status(:ok)
      expect(session.reload.tax_identifier_snapshot['value']).to eq(eu_vat_number(0))

      update.call(amount: cart.reload.total.to_s)
      expect(session.reload.tax_identifier_snapshot['value']).to eq(eu_vat_number(1))
    end

    it 'records the number of the company the cart is for by then, though the amount stays' do
      ask_for_payment
      session = cart.payment_sessions.sole
      other = Spree::Company.create!(name: 'Other', store: store)
      other.tax_identifiers.create!(kind: 'eu_vat', value: eu_vat_number(2))
      Spree::CompanyMembership.create!(company: other, customer: user, role: other.admin_role)
      cart.reload.update!(company: other)

      patch "/api/v3/store/carts/#{cart.prefixed_id}/payment_sessions/#{session.prefixed_id}", params: {}, headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(session.reload.tax_identifier_snapshot['value']).to eq(eu_vat_number(2))
    end

    it 'records the company\'s number once the buyer took their own off the cart, though the amount stays' do
      override = { kind: 'eu_vat', value: eu_vat_number(2) }
      put "/api/v3/store/carts/#{cart.prefixed_id}/tax_identifier", params: override, headers: headers, as: :json
      ask_for_payment
      session = cart.payment_sessions.sole
      expect(session.tax_identifier_snapshot['source']).to eq('override')
      delete "/api/v3/store/carts/#{cart.prefixed_id}/tax_identifier", headers: headers

      patch "/api/v3/store/carts/#{cart.prefixed_id}/payment_sessions/#{session.prefixed_id}", params: {}, headers: headers, as: :json
      session.update_columns(status: 'completed')
      set_number(eu_vat_number(1))

      expect(Spree::Cart.find(cart.id).resolved_tax_identifier.value).to eq(eu_vat_number(0))
    end

    it 'shows the new total before a payment that needs no session' do
      transfer = Spree::PaymentMethod::Check.create!(name: 'Bank transfer', store: store)
      set_number(eu_vat_number(1))
      pay = lambda {
        post "/api/v3/store/carts/#{cart.prefixed_id}/payments", params: { payment_method_id: transfer.prefixed_id }, headers: headers, as: :json
      }

      pay.call
      expect(body.dig('error', 'code')).to eq('cart_changed')
      expect(cart.payments).to be_empty

      pay.call
      expect(response).to have_http_status(:created)
      expect(BigDecimal(body['amount'])).to eq(cart.reload.total)
    end

    it 'takes no payment when the total can not be worked out' do
      allow_any_instance_of(Spree::Cart).to receive(:recalculate_totals!).
        and_return(Spree::ServiceModule::Result.new(false, nil, Spree::ServiceModule::ResultError.new('The tax service is down')))

      ask_for_payment

      expect(response).to have_http_status(:unprocessable_content)
      expect(cart.payment_sessions).to be_empty
    end

    it 'records the number of the company it was for when the buyer joins another while the gateway answers' do
      other = Spree::Company.create!(name: 'Other', store: store)
      allow_any_instance_of(Spree::PaymentSessions::Bogus).to receive(:save).and_wrap_original do |original, *arguments, **options|
        Spree::CompanyMembership.create!(company: other, customer: user, role: other.admin_role)
        original.call(*arguments, **options)
      end

      ask_for_payment

      expect(response).to have_http_status(:created)
      expect(cart.payment_sessions.sole.tax_identifier_snapshot['value']).to eq(eu_vat_number(0))
    end

    it 'drops the recorded number once the cart is no longer for the company' do
      ask_for_payment
      session = cart.payment_sessions.sole
      expect(session.tax_identifier_snapshot).to be_present
      membership.destroy!

      patch "/api/v3/store/carts/#{cart.prefixed_id}/payment_sessions/#{session.prefixed_id}", params: {}, headers: headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(session.reload.tax_identifier_snapshot).to be_nil
    end

    it 'runs again when payment is asked for once more with the same idempotency key' do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      set_number(eu_vat_number(1))
      headers['Idempotency-Key'] = 'pay-1'

      ask_for_payment
      expect(body.dig('error', 'code')).to eq('cart_changed')

      ask_for_payment
      expect(response).to have_http_status(:created)
    end

    it 'uses the number the buyer entered on the cart after payment was first asked for' do
      ask_for_payment
      put "/api/v3/store/carts/#{cart.prefixed_id}/tax_identifier", params: { kind: 'eu_vat', value: eu_vat_number(2) }, headers: headers, as: :json
      expect(response).to have_http_status(:created)
      cart.payment_sessions.sole.update_columns(status: 'completed')

      expect(Spree::Cart.find(cart.id).resolved_tax_identifier.value).to eq(eu_vat_number(2))
    end

    it 'shows the number it was paid with under its id' do
      ask_for_payment
      cart.payment_sessions.sole.update_columns(status: 'completed')

      get "/api/v3/store/carts/#{cart.prefixed_id}/tax_identifier", headers: headers

      expect(body).to eq('id' => company.tax_identifiers.sole.prefixed_id, 'kind' => 'eu_vat', 'value' => eu_vat_number(0))
    end

    it 'keeps having none when it was paid without one' do
      company.tax_identifiers.sole.destroy!
      ask_for_payment
      set_number(eu_vat_number(1))
      cart.payment_sessions.sole.update_columns(status: 'completed')

      expect(Spree::Cart.find(cart.id).resolved_tax_identifier).to be_nil
    end
  end

  describe 'registering a company' do
    before { stub_store_preferences(company_registration: true) }

    it 'takes the numbers when signed in' do
      membership.destroy!
      post '/api/v3/store/companies', params: { name: 'New Co', tax_identifiers: [{ kind: 'eu_vat', value: eu_vat_number(0) }] },
                                      headers: headers, as: :json

      expect(response).to have_http_status(:created)
      expect(store.companies.find_by!(name: 'New Co').tax_identifiers.sole.value).to eq(eu_vat_number(0))
    end

    it 'takes a numbered list from a form post' do
      membership.destroy!
      post '/api/v3/store/companies', params: { name: 'New Co', tax_identifiers: { '0' => { kind: 'gb_vat', value: 'GB1' } } }, headers: headers

      expect(response).to have_http_status(:created)
      expect(store.companies.find_by!(name: 'New Co').tax_identifiers.sole.value).to eq('GB1')
    end

    it 'takes a lone number sent without its list' do
      membership.destroy!
      post '/api/v3/store/companies', params: { name: 'New Co', tax_identifiers: { kind: 'gb_vat', value: 'GB1' } }, headers: headers, as: :json

      expect(response).to have_http_status(:created)
      expect(store.companies.find_by!(name: 'New Co').tax_identifiers.sole.value).to eq('GB1')
    end

    it 'creates neither account nor company when a number is malformed' do
      post '/api/v3/store/customers',
           params: { email: 'new-buyer@example.com', password: 'secret-pass-1', password_confirmation: 'secret-pass-1',
                     company: { name: 'New Co', tax_identifiers: [{ kind: 'eu_vat', value: 'nonsense' }] } },
           headers: api_key_headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(body.dig('error', 'details')).to have_key('company.tax_identifiers[0].value')
      expect(store.customers.find_by(email: 'new-buyer@example.com')).to be_nil
      expect(store.companies.find_by(name: 'New Co')).to be_nil
    end
  end
end
