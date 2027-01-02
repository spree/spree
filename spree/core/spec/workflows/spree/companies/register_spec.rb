require 'spec_helper'

RSpec.describe Spree::Companies::Register do
  use_record_fixtures

  let(:store) { @default_store }
  let(:customer) { create_customer(email: 'founder@example.com') }

  before { stub_store_preferences(company_registration: true) }

  def register(**arguments)
    described_class.call(store: store, customer: customer, name: 'Acme Trading', **arguments)
  end

  it 'founds a root company with the founder as its Admin' do
    result = register

    expect(result).to be_success
    company = result.value
    expect(company).to be_persisted
    expect(company.kind).to eq('company')
    expect(company.parent_id).to be_nil
    expect(company.store).to eq(store)
    expect(company.memberships.sole).to have_attributes(customer: customer, role: company.admin_role)
    expect(company.registered_by).to eq(customer)
    expect(company).to be_pending
  end

  it 'refuses when the store does not let customers register companies' do
    stub_store_preferences(company_registration: false)

    result = register

    expect(result).to be_failure
    expect(result.error.value.of_kind?(:base, :company_registration_disabled)).to be(true)
    expect(store.companies.where(name: 'Acme Trading')).to be_empty
  end

  it 'activates the company at once when the store approves companies automatically' do
    stub_store_preferences(auto_approve_companies: true)

    expect(register.value).to be_active
  end

  it 'stores the registration answers under metadata' do
    result = register(registration: { vat_number: 'PL123', trade: 'electronics' })

    expect(result.value.metadata['registration']).to eq(
      'vat_number' => 'PL123', 'trade' => 'electronics'
    )
  end

  describe 'with tax numbers' do
    it 'saves them with the company' do
      result = register(tax_identifiers: [{ kind: 'eu_vat', value: eu_vat_number(0) }, { kind: 'gb_vat', value: 'gb 123456789' }])

      expect(result.value.tax_identifiers.reload.pluck(:kind, :value)).to contain_exactly(
        ['eu_vat', eu_vat_number(0)], %w[gb_vat GB123456789]
      )
      expect(result.value.tax_identifiers.map(&:customer_changed_at)).to all(be_present)
    end

    it 'founds nothing when one is malformed, and names it' do
      result = register(tax_identifiers: [{ kind: 'gb_vat', value: 'GB123456789' }, { kind: 'eu_vat', value: 'nonsense' }])

      expect(result).to be_failure
      expect(result.error.value.attribute_names).to eq([:'tax_identifiers[1].value'])
      expect(result.error.value.full_messages.sole).to start_with('Number ')
      expect(store.companies.where(name: 'Acme Trading')).to be_empty
      expect(Spree::TaxIdentifier.where(value: 'GB123456789')).to be_empty
    end

    it 'refuses two of one kind' do
      result = register(tax_identifiers: [{ kind: 'gb_vat', value: 'GB1' }, { kind: 'gb_vat', value: 'GB2' }])

      expect(result.error.value.attribute_names).to eq([:'tax_identifiers[1].kind'])
    end

    it 'refuses more than a form would send' do
      result = register(tax_identifiers: Array.new(described_class::MAX_TAX_IDENTIFIERS + 1) { |i| { kind: "kind_#{i}", value: '1' } })

      expect(result.error.value.attribute_names).to eq([:tax_identifiers])
    end
  end

  it 'keeps registration answers beside other metadata' do
    result = register(metadata: { source: 'campaign' }, registration: { trade: 'tools' })

    expect(result.value.metadata).to eq(
      'source' => 'campaign', 'registration' => { 'trade' => 'tools' }
    )
  end

  it 'publishes company.registered' do
    allow(Spree::Events).to receive(:enabled?).and_return(true)
    allow(Spree::Events).to receive(:publish)

    register

    expect(Spree::Events).to have_received(:publish).with('company.registered', anything, anything)
  end

  it 'names the customer and carries their answers in the company.registered metadata' do
    allow(Spree::Events).to receive(:enabled?).and_return(true)
    allow(Spree::Events).to receive(:publish)

    register(registration: { vat_number: 'PL123' })

    expect(Spree::Events).to have_received(:publish).with(
      'company.registered', anything, { customer_id: customer.prefixed_id, registration: { 'vat_number' => 'PL123' } }
    )
  end

  it 'asks an unconfirmed founder to confirm their email' do
    allow(customer).to receive(:publish_event).and_call_original
    register

    expect(customer).to have_received(:publish_event).with('customer.email_confirmation_requested', anything)
  end

  it 'tells nobody about a company the caller takes back' do
    allow(Spree::Events).to receive(:enabled?).and_return(true)
    allow(Spree::Events).to receive(:publish)
    ApplicationRecord.transaction do
      expect(register).to be_success
      raise ActiveRecord::Rollback
    end

    expect(Spree::Events).not_to have_received(:publish).with('company.registered', anything, anything)
    expect(Spree::Events).not_to have_received(:publish).with('customer.email_confirmation_requested', anything, anything)
  end

  it 'fails on an invalid company without creating anything' do
    result = nil

    expect { result = described_class.call(store: store, customer: customer, name: '') }.
      not_to change(store.companies, :count)
    expect(result).to be_failure
    expect(customer.company_memberships.count).to eq(0)
  end

  it 'keeps no company when its founder cannot be made a member' do
    allow_any_instance_of(Spree::CompanyMembership).to receive(:save).and_return(false)

    expect(register).to be_failure
    expect(store.companies.where(name: 'Acme Trading')).to be_empty
  end

  describe 'registration answers' do
    it 'accepts scalar answers' do
      result = register(registration: { vat_number: 'PL123', employees: 50, exporter: true, fax: nil })

      expect(result).to be_success
    end

    it 'refuses nested answers' do
      result = register(registration: { address: { city: 'Warsaw' } })

      expect(result).to be_failure
      expect(result.error.to_s).to include('Registration answers')
      expect(store.companies.where(name: 'Acme Trading')).to be_empty
    end

    it 'refuses too many answers' do
      answers = (1..(described_class::MAX_REGISTRATION_ANSWERS + 1)).to_h { |index| ["question_#{index}", 'yes'] }

      expect(register(registration: answers)).to be_failure
    end

    it 'refuses an over-long answer' do
      expect(register(registration: { notes: 'a' * (described_class::MAX_REGISTRATION_VALUE_LENGTH + 1) })).to be_failure
    end

    it 'refuses an over-long number' do
      expect(register(registration: { employees: 10**described_class::MAX_REGISTRATION_VALUE_LENGTH })).to be_failure
    end

    it 'refuses an over-long question' do
      expect(register(registration: { ('q' * (described_class::MAX_REGISTRATION_KEY_LENGTH + 1)) => 'yes' })).to be_failure
    end
  end

  describe 'the one-root guard' do
    it 'refuses a second founding by the same customer' do
      register

      result = register

      expect(result).to be_failure
      expect(result.error.to_s).to include('already registered a company')
      expect(customer.companies.roots.count).to eq(1)
    end

    it 'refuses even under a different name' do
      register

      result = described_class.call(store: store, customer: customer, name: 'Other Business')

      expect(result).to be_failure
    end

    # Being invited into somebody's organization is not having founded one.
    it 'lets an invited division member found their own business' do
      root = Spree::Company.create!(store: store, name: 'Parent')
      division = Spree::Company.create!(store: store, name: 'Berlin', kind: 'division', parent: root)
      Spree::CompanyMembership.create!(company: division, customer: customer)

      expect(register).to be_success
    end

    it 'refuses a customer already holding a membership on any root' do
      Spree::CompanyMembership.create!(company: Spree::Company.create!(store: store, name: 'Joined'), customer: customer)

      expect(register).to be_failure
    end
  end

  describe 'the validate hook' do
    before { Spree.hooks.clear! }
    after { Spree.hooks.clear! }

    it 'lets a handler veto the registration before anything persists' do
      Spree.hooks.register('companies.register.validate') do |workflow|
        workflow.errors.add(:base, 'screening failed')
        workflow.reject!
      end

      result = register

      expect(result).to be_failure
      expect(result.error.to_s).to include('screening failed')
      expect(store.companies.where(name: 'Acme Trading')).to be_empty
    end

    it 'exposes the built, unsaved company to handlers' do
      seen = nil
      Spree.hooks.register('companies.register.validate') do |workflow|
        seen = [workflow.company.name, workflow.company.persisted?]
      end

      register

      expect(seen).to eq(['Acme Trading', false])
    end

    it 'does not fire when an invitation is accepted' do
      fired = false
      Spree.hooks.register('companies.register.validate') { |_workflow| fired = true }
      invitation = Spree::CompanyInvitation.create!(company: Spree::Company.create!(store: store, name: 'Inviting'), email: 'invitee@example.com')

      result = Spree::CompanyInvitations::Accept.call(
        invitation: invitation,
        customer_attributes: { password: 'password123', password_confirmation: 'password123' }
      )

      # Asserted, so an acceptance that failed before the hooks could run
      # cannot pass this example by never reaching them.
      expect(result).to be_success
      expect(fired).to be(false)
    end
  end
end
