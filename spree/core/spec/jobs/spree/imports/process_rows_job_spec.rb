require 'spec_helper'

RSpec.describe Spree::Imports::ProcessRowsJob, type: :job do
  let(:admin) { Spree.admin_user_class.create!(email: 'admin@example.com', password: 'secret123') }
  let(:import) { Spree::Imports::Products.create!(store: @default_store, user: admin, status: :processing) }

  it 'warns and delegates to ProcessJob, skipping row creation' do
    expect(Spree::Deprecation).to receive(:warn).with(/ProcessRowsJob is deprecated/)
    expect(Spree::Imports::ProcessJob).to receive(:perform_now).with(import.id, skip_row_creation: true)

    described_class.perform_now(import.id)
  end
end
