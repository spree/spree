require 'spec_helper'

describe Spree::UserRoles do
  use_record_fixtures

  let(:test_user) { spree_customers(:jane) }
  let(:current_store) { @default_store }
  let!(:role) { Spree::Role.create!(resource: @default_store, name: 'test') }

  describe '#add_role' do
    it 'adds a role to the user' do
      test_user.add_role('test')

      expect(test_user.has_spree_role?('test', current_store)).to be_truthy
    end
  end

  describe '#remove_role' do
    it 'removes a role from the user' do
      test_user.add_role('test')
      test_user.remove_role('test')

      expect(test_user.has_spree_role?('test')).to be_falsy
    end

    context 'when a resource parameter is provided' do
      let(:resource) { spree_stores(:other) }
      # A role belongs to what it governs, so the grant needs one here.
      let!(:resource_role) { Spree::Role.create!(name: 'test', resource: resource) }

      before { test_user.add_role('test', resource) }

      it 'removes a role from the user for the resource' do
        test_user.remove_role('test', resource)

        expect(test_user.has_spree_role?('test', resource)).to be_falsy
      end
    end
  end

  describe '#has_spree_role?' do
    subject { test_user.has_spree_role?('test') }

    context 'with a role' do
      before { test_user.spree_roles << role }

      it { is_expected.to be_truthy }
    end

    context 'without a role' do
      it { is_expected.to be_falsy }
    end

    context 'when a resource parameter is provided' do
      let(:resource) { spree_stores(:other) }
      # A role belongs to what it governs, so the grant needs one here.
      let!(:resource_role) { Spree::Role.create!(name: 'test', resource: resource) }

      context 'when the user has the role for the resource' do
        before { test_user.add_role('test', resource) }

        it 'returns true' do
          expect(test_user.has_spree_role?('test', resource)).to be_truthy
        end
      end

      context 'when the user does not have the role for the resource' do
        it 'returns false' do
          expect(test_user.has_spree_role?('test', resource)).to be_falsy
        end
      end
    end
  end

  describe '#spree_admin?' do
    it do
      expect(spree_admin_users(:admin).spree_admin?).to be true
      expect(spree_customers(:sam).spree_admin?).to be false
    end

    context 'when a resource parameter is provided' do
      let(:resource) { spree_stores(:other) }

      it 'checks against the resource' do
        Spree::Role.default_admin_role(resource)
        admin_user = spree_admin_users(:admin)
        expect(admin_user.spree_admin?(resource)).to be false

        admin_user.add_role('admin', resource)
        expect(admin_user.spree_admin?(resource)).to be true
      end
    end
  end
end
