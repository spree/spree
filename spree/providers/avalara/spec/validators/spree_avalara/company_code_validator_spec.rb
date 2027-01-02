require 'spec_helper'

RSpec.describe SpreeAvalara::CompanyCodeValidator do
  use_record_fixtures

  let(:store) { spree_stores(:other) }
  let(:entity) do
    Spree::BusinessEntity.create!(
      name: 'Acme Trading 1 GmbH',
      registration_number: 'HRB 123456',
      address: Spree::Address.new(address1: '1 Lovely Street', city: 'New York', country_code: 'US', state_code: 'NY', postal_code: '10118'),
      store: store
    )
  end
  let(:integration) do
    SpreeAvalara::Integration.create!(
      store: store,
      preferred_account_number: '2000000000',
      preferred_license_key: 'test_license_key',
      preferred_company_code: 'DEFAULT'
    ).tap { |integration| integration.update_column(:active, true) }
  end
  let(:client) { instance_double(SpreeAvalara::Client, company_exists?: true) }

  before do
    allow(SpreeAvalara::Integration).to receive(:active_for).and_return(integration)
    allow(integration).to receive(:client).and_return(client)
  end

  it 'is run on every external reference' do
    expect(Spree.validators.external_references).to include(described_class)
  end

  it "records a code the store's Avalara account holds" do
    entity.set_external_id('avalara', 'EU-GMBH')

    expect(client).to have_received(:company_exists?).with('EU-GMBH')
    expect(entity.external_id_for('avalara')).to eq('EU-GMBH')
  end

  # Otherwise the first checkout of that company's markets is refused.
  it 'refuses a code the account does not hold, in the words connecting the integration uses' do
    allow(client).to receive(:company_exists?).and_return(false)

    expect { entity.set_external_id('avalara', 'TYPO') }.to raise_error(
      ActiveRecord::RecordInvalid, /Company code TYPO was not found in this Avalara account/
    )
    expect(entity.external_id_for('avalara')).to be_nil
  end

  it 'asks again only when the code changes' do
    entity.set_external_id('avalara', 'EU-GMBH')
    entity.set_external_id('avalara', 'EU-GMBH', metadata: { 'checked' => true })

    expect(client).to have_received(:company_exists?).once
  end

  it 'leaves other systems and other records alone' do
    entity.set_external_id('erp', 'CO-02')
    spree_products(:elsewhere).set_external_id('avalara', 'P0000000')

    expect(client).not_to have_received(:company_exists?)
  end

  it 'has no account to ask while nothing is connected' do
    allow(SpreeAvalara::Integration).to receive(:active_for).and_return(nil)

    entity.set_external_id('avalara', 'EU-GMBH')

    expect(entity.external_id_for('avalara')).to eq('EU-GMBH')
  end

  # Saving settings must not depend on Avalara being up. The code is sent as
  # typed, and a wrong one shows at the first calculation.
  it 'records the code and reports the failure when Avalara cannot be asked' do
    allow(client).to receive(:company_exists?).and_raise(SpreeAvalara::RequestError.new('execution expired'))
    allow(Rails.error).to receive(:report)

    entity.set_external_id('avalara', 'EU-GMBH')

    expect(entity.external_id_for('avalara')).to eq('EU-GMBH')
    expect(Rails.error).to have_received(:report).with(
      an_instance_of(SpreeAvalara::RequestError), hash_including(handled: true, source: 'spree_avalara')
    )
  end
end
