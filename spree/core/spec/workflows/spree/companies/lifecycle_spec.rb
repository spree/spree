require 'spec_helper'

RSpec.describe 'Spree::Companies status workflows' do
  use_record_fixtures

  let(:company) { Spree::Company.create!(store: @default_store, name: 'Acme Trading') }

  # Each workflow, the statuses it moves a company from, and where to.
  {
    Spree::Companies::Approve => { from: %w[pending denied suspended closed], to: 'active', event: 'company.approved' },
    Spree::Companies::Deny => { from: %w[pending], to: 'denied', event: 'company.denied' },
    Spree::Companies::Suspend => { from: %w[active], to: 'suspended', event: 'company.suspended' },
    Spree::Companies::Close => { from: %w[active suspended], to: 'closed', event: 'company.closed' }
  }.each do |workflow, move|
    describe workflow do
      move[:from].each do |status|
        it "moves a #{status} company to #{move[:to]}" do
          company.update!(status: status)
          allow(company).to receive(:publish_event).and_call_original

          expect(workflow.call(company: company)).to be_success
          expect(company.reload.status).to eq(move[:to])
          expect(company).to have_received(:publish_event).with(move[:event])
        end
      end

      (Spree::Company.statuses - move[:from]).each do |status|
        it "refuses a company that is #{status}" do
          company.update!(status: status)

          expect(workflow.call(company: company)).to be_failure
          expect(company.reload.status).to eq(status)
        end
      end
    end
  end

  describe 'the validate hook' do
    before { Spree.hooks.clear! }
    after { Spree.hooks.clear! }

    it 'can refuse an approval' do
      company.update!(status: 'pending')
      Spree.hooks.register('companies.approve.validate') { |workflow| workflow.reject!('Missing paperwork') }

      expect(Spree::Companies::Approve.call(company: company)).to be_failure
      expect(company.reload).to be_pending
    end
  end
end
