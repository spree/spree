require 'spec_helper'

RSpec.describe Spree::Invitations::Accept do
  use_record_fixtures

  subject { described_class.call(invitation: invitation) }

  let(:invitation) do
    Spree::Invitation.create!(
      role: Spree::Role.create!(name: 'Role 1', resource: @default_store),
      email: 'invitee1@example.com',
      inviter: spree_admin_users(:admin),
      invitee: invitee
    )
  end
  let(:invitee) { Spree.admin_user_class.create!(email: 'invitee1@example.com', password: 'secret123') }

  it 'marks the invitation accepted and stamps the time' do
    expect { subject }.to change { invitation.reload.status }.from('pending').to('accepted')
    expect(invitation.accepted_at).to be_present
  end

  it 'grants the invitee the role they were invited to' do
    subject

    expect(invitation.role_user.user).to eq(invitee)
    expect(invitation.role_user.role).to eq(invitation.role)
  end

  it 'publishes invitation.accepted', events: true do
    allow(invitation).to receive(:publish_event).with(anything)
    expect(invitation).to receive(:publish_event).with('invitation.accepted')

    subject
  end

  context 'when already accepted' do
    before { invitation.update!(status: 'accepted') }

    it 'refuses' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_already_accepted)
    end
  end

  context 'when expired' do
    before { invitation.update_column(:expires_at, 1.day.ago) }

    it 'refuses and leaves the invitation pending' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_expired)
      expect(invitation.reload.status).to eq('pending')
    end
  end

  context 'when it has no expiry and was created more than two weeks ago' do
    before { invitation.update_columns(expires_at: nil, created_at: 15.days.ago) }

    it 'refuses it as expired' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_expired)
      expect(invitation.reload.status).to eq('pending')
    end
  end

  # A resend rotated the token after the caller loaded the invitation.
  context 'when resent while loaded' do
    before { Spree::Invitation.find(invitation.id).regenerate_token }

    it 'refuses the superseded token and grants no role' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_not_acceptable)
      expect(invitation.reload.status).to eq('pending')
    end
  end

  # A removal from staff revoked it after the caller loaded it.
  context 'when revoked while loaded' do
    before { Spree::Invitation.find(invitation.id).destroy }

    it 'refuses and grants no role' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_not_acceptable)
      expect(Spree::RoleUser.where(user: invitee)).not_to exist
    end
  end

  # Each invitation can be for a different role; only the first one counts.
  context 'when the invitee joined through another invitation' do
    before do
      other = Spree::Invitation.create!(
        role: Spree::Role.create!(name: 'Role 2', resource: invitation.resource),
        email: 'invitee1-again@example.com',
        inviter: spree_admin_users(:admin),
        invitee: invitee
      )
      described_class.call(invitation: other)
    end

    it 'refuses and adds no role' do
      expect { subject }.not_to change(Spree::RoleUser.where(user: invitee), :count)
      expect(subject.error.value).to eq(:invitation_invitee_already_member)
      expect(invitation.reload.status).to eq('pending')
    end
  end

  # A transaction never blocks on its own lock, so these need real
  # connections and committed rows.
  context 'when racing another change to the same team', if: %w[postgres mysql].include?(ENV.fetch('DB', nil)) do
    self.use_transactional_tests = false

    let(:seller) { Spree::Seller.create!(store: @default_store, name: 'Race acceptance') }
    let(:invitee) { Spree.admin_user_class.create!(email: 'racer@example.com', password: 'secret123') }
    let!(:held) { Queue.new }

    def invite(name)
      Spree::Invitation.create!(
        invitee: invitee, resource: seller, role: Spree::Role.create!(resource: seller, name: name),
        email: "#{name}@example.com", inviter: spree_admin_users(:admin)
      )
    end

    # Runs `first` until it holds its locks, then `second`, each on its own
    # connection. Returns both results and how long `second` took, which
    # shows it waited for `first` to commit.
    def in_order(first, second)
      first_thread = Thread.new { ActiveRecord::Base.connection_pool.with_connection { first.call } }
      raise 'the first transaction never took its locks' unless held.pop(timeout: 10)

      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      second_result = Thread.new { ActiveRecord::Base.connection_pool.with_connection { second.call } }.value
      waited = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      [first_thread.value, second_result, waited]
    end

    def accept(invitation)
      -> { described_class.call(invitation: Spree::Invitation.find(invitation.id)) }
    end

    def remove_invitee(hold: false)
      lambda do
        Spree::Seller.find(seller.id).then do |locked|
          locked.with_lock do
            hold_locks if hold
            locked.remove_user(invitee)
          end
        end
      end
    end

    def hold_locks
      held << true
      sleep 0.3
    end

    # Everything here is committed, so delete exactly what this example added.
    before do
      @existing = { roles: Spree::Role.ids, users: Spree.admin_user_class.ids, role_users: Spree::RoleUser.ids }
    end

    # An acceptance holds the seller and invitation locks for a while before
    # granting its role, so the other transaction starts while they are held.
    before do
      allow_any_instance_of(described_class).to(receive(:grant_role).and_wrap_original do |original|
        hold_locks
        original.call
      end)
    end

    after do
      Spree::Invitation.with_deleted.where(resource: seller).delete_all
      Spree::RoleUser.where.not(id: @existing[:role_users]).delete_all
      Spree::Role.where.not(id: @existing[:roles]).delete_all
      seller.really_destroy!
      Spree.admin_user_class.where.not(id: @existing[:users]).find_each(&:destroy!)
    end

    it 'grants only the first of two invitations to the same person' do
      first_invitation, second_invitation = %w[race_a race_b].map { |name| invite(name) }

      first, second, waited = in_order(accept(first_invitation), accept(second_invitation))

      expect(waited).to be >= 0.2
      expect(first).to be_success
      expect(second.error.value).to eq(:invitation_invitee_already_member)
      expect(Spree::RoleUser.where(user: invitee).pluck(:role_id)).to eq([first_invitation.role_id])
    end

    # Removal takes the seller and then the invitations, in the order
    # acceptance takes them, so neither can wait on the other forever.
    it 'removes the role an acceptance granted when the removal waited for it' do
      invitation = invite('race_a')

      accepted, _, waited = in_order(accept(invitation), remove_invitee)

      expect(waited).to be >= 0.2
      expect(accepted).to be_success
      expect(Spree::RoleUser.where(user: invitee)).not_to exist
    end

    it 'refuses an acceptance that waited for a removal revoking its invitation' do
      invitation = invite('race_a')

      _, refused, waited = in_order(remove_invitee(hold: true), accept(invitation))

      expect(waited).to be >= 0.2
      expect(refused.error.value).to eq(:invitation_not_acceptable)
      expect(Spree::RoleUser.where(user: invitee)).not_to exist
    end
  end

  context 'without an invitee' do
    let(:invitee) { nil }

    it 'refuses' do
      expect(subject).not_to be_success
      expect(subject.error.value).to eq(:invitation_invitee_missing)
    end
  end
end
