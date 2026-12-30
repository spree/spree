require 'spec_helper'

RSpec.describe Spree::Variants::TouchJob, type: :job do
  use_record_fixtures :catalog

  let(:variant1) { spree_variants(:large_mug) }
  let(:variant2) { spree_variants(:large_hoodie) }

  before do
    variant1.update_column(:updated_at, 1.day.ago)
    variant2.update_column(:updated_at, 1.day.ago)
  end

  it 'touches all variants with the given IDs' do
    original_updated_at1 = variant1.reload.updated_at
    original_updated_at2 = variant2.reload.updated_at

    described_class.perform_now([variant1.id, variant2.id])

    expect(variant1.reload.updated_at).to be > original_updated_at1
    expect(variant2.reload.updated_at).to be > original_updated_at2
  end

  it 'handles empty array' do
    expect { described_class.perform_now([]) }.not_to raise_error
  end
end
