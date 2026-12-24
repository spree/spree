require 'spec_helper'

RSpec.describe Spree::Exports::GenerateJob, type: :job do
  use_record_fixtures

  let(:store) { @default_store }
  let(:user) { spree_admin_users(:admin) }
  let!(:export) { Spree::Exports::Products.create!(store: store, user: user, format: 'csv') }

  describe '#perform' do
    subject(:perform_job) { described_class.perform_now(export.prefixed_id) }

    it 'calls generate on the export' do
      expect_any_instance_of(Spree::Export).to receive(:generate)
      perform_job
    end
  end
end
