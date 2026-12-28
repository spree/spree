# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::AdminUserSerializer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin_user) { spree_admin_users(:admin) }

  subject { described_class.new(admin_user, params: { store: store, staff_records: true }).to_h }

  describe 'stores' do
    it 'lists every store the user holds a role on, not just the current one' do
      other_store = spree_stores(:other)
      Spree::RoleUser.create!(user: admin_user, role: Spree::Role.default_admin_role(other_store))

      expect(subject['stores']).to contain_exactly(
        { id: store.prefixed_id, name: store.name, code: store.code },
        { id: other_store.prefixed_id, name: other_store.name, code: other_store.code }
      )
    end

    it 'does not duplicate a store the user holds multiple roles on' do
      Spree::RoleUser.create!(user: admin_user, role: Spree::Role.create!(name: 'Role 1', resource: @default_store))

      expect(subject['stores'].map { |s| s[:id] }).to eq([store.prefixed_id])
    end
  end
end
