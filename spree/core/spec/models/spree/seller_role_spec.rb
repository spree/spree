require 'spec_helper'

RSpec.describe Spree::SellerRole, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:user) { Spree.admin_user_class.create!(email: 'packer@example.com', password: 'secret123') }

  def linked_role(seller, definition)
    seller.roles.find_by!(seller_role: definition)
  end

  def invite(seller, definition, email)
    Spree::Invitation.create!(resource: seller, role: linked_role(seller, definition), email: email, inviter: spree_admin_users(:admin))
  end

  describe 'creating a definition' do
    it 'gives every existing seller a linked row' do
      sellers = %w[Northwind Lakeside].map { |name| Spree::Seller.create!(store: store, name: name) }
      definition = described_class.create!(store: store, name: 'Packer', permissions: %w[read_orders])

      rows = sellers.map { |seller| linked_role(seller, definition) }

      expect(rows.pluck(:name)).to all(eq(definition.prefixed_id))
      expect(rows).to all(have_attributes(name: 'Packer', permissions: %w[read_orders], mutable?: false))
    end

    it 'does not fan out the Owner definition' do
      seller = Spree::Seller.create!(store: store, name: 'Northwind')
      Spree::Role.default_admin_role(seller)

      expect { described_class.owner_for(store) }.not_to(change { seller.roles.count })
    end
  end

  describe 'creating a seller' do
    it 'gets a row for each definition except the Owner' do
      owner = described_class.owner_for(store)
      definition = described_class.create!(store: store, name: 'Packer', permissions: %w[read_orders])

      seller = Spree::Seller.create!(store: store, name: 'Northwind')

      expect(seller.roles.pluck(:seller_role_id)).to eq([definition.id])
      expect(Spree::Role.default_admin_role(seller)).to have_attributes(seller_role: owner, name: 'Owner', owner?: true)
    end
  end

  describe 'reading through the link' do
    let(:seller) { Spree::Seller.create!(store: store, name: 'Northwind') }
    let!(:definition) { described_class.create!(store: store, name: 'Packer', description: 'Packs', permissions: %w[read_orders]) }

    it 'follows a rename and a permission change without touching the row' do
      definition.update!(name: 'Shipping', description: 'Ships', permissions: %w[write_orders])

      role = linked_role(seller, definition)
      expect(role).to have_attributes(name: 'Shipping', description: 'Ships', permissions: %w[write_orders])
      expect(role[:name]).to eq(definition.prefixed_id)
    end

    it 'grants the definition’s permissions to members' do
      seller.add_user(user, linked_role(seller, definition))
      ability = Spree.ability_class.new(user, store: store, resource: seller)

      expect(ability.permission_keys).to include('read_orders')
      expect(ability.permission_keys).not_to include('write_orders')
    end

    it 'refuses writes to name, description and permissions on the row' do
      role = linked_role(seller, definition)

      expect(role.update(permissions: %w[write_orders])).to be(false)
      expect(role.update(description: 'Mine')).to be(false)
    end

    it 'matches a linked role by its definition’s name in add_role and has_spree_role?' do
      user.add_role('Packer', seller)

      expect(user.has_spree_role?('Packer', seller)).to be(true)
      user.remove_role('Packer', seller)
      expect(user.has_spree_role?('Packer', seller)).to be(false)
    end

    it 'follows the catalog for an Owner holding all permissions' do
      owner_role = Spree::Role.default_admin_role(seller)

      expect(owner_role.permissions).to match_array(Spree.permissions.grantable_keys(:seller))
    end
  end

  describe '.add_starter_roles' do
    it 'leaves out permissions the app no longer offers sellers' do
      allow(Spree.permissions).to receive(:grantable_keys).and_call_original
      allow(Spree.permissions).to(receive(:grantable_keys).with(:seller).
        and_wrap_original { |original, *args| original.call(*args) - %w[write_package_types read_package_types read_seller_earnings] })

      described_class.add_starter_roles(store)

      expect(store.seller_roles.find_by!(name: 'Manager').permissions).not_to include('write_package_types')
      expect(store.seller_roles.find_by!(name: 'Finance').permissions).to eq(%w[read_dashboard read_orders])
    end
  end

  describe 'validations' do
    it 'refuses a name that would pass as an owner' do
      expect(described_class.new(store: store, name: 'ADMIN')).not_to be_valid
    end

    it 'refuses permissions a seller cannot hold' do
      definition = described_class.new(store: store, name: 'Staffer', permissions: %w[write_settings])

      expect(definition).not_to be_valid
      expect(definition.errors[:permissions]).to be_present
    end

    it 'accepts all_permissions only on the Owner' do
      expect(described_class.new(store: store, name: 'Everything', all_permissions: true)).not_to be_valid
    end

    it 'keeps the Owner able to run onboarding and its team' do
      owner = described_class.owner_for(store)

      expect(owner.update(all_permissions: false, permissions: %w[read_orders])).to be(false)
      expect(owner.update(all_permissions: false, permissions: %w[write_seller_profile write_seller_team write_orders])).to be(true)
    end
  end

  describe '#destroy' do
    let(:seller) { Spree::Seller.create!(store: store, name: 'Northwind') }
    let!(:definition) { described_class.create!(store: store, name: 'Packer', permissions: %w[read_orders]) }

    # A seller being created inserts its row under the same lock, so the
    # delete waits for it rather than leaving that row behind.
    it 'locks the store first, as seller creation does' do
      allow(described_class).to receive(:lock_store).and_call_original

      definition.destroy

      expect(described_class).to have_received(:lock_store).with(store.id)
    end

    it 'removes its rows and the expired invitations to them' do
      expired = invite(seller, definition, 'late@example.com')
      expired.update_columns(expires_at: 1.day.ago)

      expect(definition.destroy).to be_truthy
      expect(seller.roles.where(seller_role_id: definition.id)).to be_empty
      expect(Spree::Invitation.exists?(expired.id)).to be(false)
    end

    it 'is refused while someone holds it, naming the seller' do
      seller.add_user(user, linked_role(seller, definition))

      expect(definition.destroy).to be(false)
      expect(definition.errors.full_messages.join).to include('Northwind')
    end

    it 'is refused while an invitation to it can still be accepted' do
      invite(seller, definition, 'new@example.com')

      expect(definition.destroy).to be(false)
    end

    it 'is refused for the Owner' do
      expect(described_class.owner_for(store).destroy).to be(false)
    end
  end

  describe 'unlinked owners' do
    let(:seller) { Spree::Seller.create!(store: store, name: 'Northwind') }
    let!(:owner_role) do
      Spree::Role.create!(resource: seller, name: Spree::Role::ADMIN_ROLE, mutable: false, permissions: %w[read_orders write_seller_profile])
    end
    let(:owner) { described_class.owner_for(store) }

    it 'lists them with the permissions linking would give back' do
      changes = owner.unlinked_seller_changes

      expect(changes.map(&:seller)).to eq([seller])
      expect(changes.first.gained_permissions).to include('write_orders')
      expect(changes.first.gained_permissions).not_to include('read_orders')
    end

    it 'links them on request, keeping the stored permissions' do
      owner.link_sellers!

      expect(owner_role.reload).to have_attributes(seller_role: owner, name: 'Owner')
      expect(owner_role[:permissions]).to eq(%w[read_orders write_seller_profile])
      expect(owner.unlinked_sellers).to be_empty
    end
  end

  describe '#link_sellers!' do
    it 'refuses a definition deleted while the request waited' do
      definition = described_class.create!(store: store, name: 'Packer', permissions: %w[read_orders])
      stale = described_class.find(definition.id)
      definition.destroy!
      Spree::Seller.create!(store: store, name: 'Northwind')

      expect { stale.link_sellers! }.to raise_error(ActiveRecord::RecordNotFound)
      expect(Spree::Role.where(seller_role_id: definition.id)).to be_empty
    end
  end

  # A transaction never blocks on its own lock, so this needs real
  # connections and committed rows.
  context 'when a seller and a definition are created at the same moment', if: %w[postgres mysql].include?(ENV.fetch('DB', nil)) do
    self.use_transactional_tests = false

    def remove_race_records
      seller_ids = Spree::Seller.with_deleted.where('name LIKE ?', 'Race %').ids
      Spree::Role.where(resource_type: 'Spree::Seller', resource_id: seller_ids).delete_all
      Spree::Seller.with_deleted.where(id: seller_ids).delete_all
      described_class.where(store: store).where('name LIKE ?', 'Race %').delete_all
    end

    before { remove_race_records }
    after { remove_race_records }

    it 'links the seller to the definition whichever commits first' do
      # Each side waits after its insert, so without the store lock both would
      # read before the other commits and miss it.
      allow_any_instance_of(Spree::Seller).to(receive(:link_seller_roles).and_wrap_original do |original|
        sleep 0.2
        original.call
      end)
      allow_any_instance_of(described_class).to(receive(:link_existing_sellers).and_wrap_original do |original|
        sleep 0.2
        original.call
      end)

      3.times do |attempt|
        gate = Queue.new
        threads = [
          Thread.new do
            gate.pop
            ActiveRecord::Base.connection_pool.with_connection do
              described_class.create!(store: store, name: "Race #{attempt}")
            end
          end,
          Thread.new do
            gate.pop
            ActiveRecord::Base.connection_pool.with_connection { Spree::Seller.create!(store: store, name: "Race #{attempt}") }
          end
        ]
        2.times { gate << true }
        threads.each(&:join)

        seller = Spree::Seller.find_by!(name: "Race #{attempt}")
        definition = described_class.find_by!(store: store, name: "Race #{attempt}")
        expect(seller.roles.where(seller_role: definition)).to exist
      end
    end
  end
end
