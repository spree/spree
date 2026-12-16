require 'spec_helper'

RSpec.describe SpreeAvalara::CompanyCodeValidator do
  let(:store) { create(:store) }
  let(:entity) { create(:business_entity, store: store) }
  let(:integration) { create(:avalara_integration, :active, store: store) }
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
    create(:product, store: store).set_external_id('avalara', 'P0000000')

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
