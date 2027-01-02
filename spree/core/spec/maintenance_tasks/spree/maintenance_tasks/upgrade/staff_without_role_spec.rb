require 'spec_helper'

RSpec.describe Spree::MaintenanceTasks::Upgrade::StaffWithoutRole do
  let(:store) { @default_store }
  let(:staff) do
    Spree.admin_user_class.create!(
      password: 'secret123',
      first_name: 'Ada',
      last_name: 'Admin',
      email: 'second-store@example.com'
    ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }
  end
  let!(:role_less) do
    staff.role_users.first.tap { |role_user| role_user.update_columns(role_id: nil) }
  end

  def run_task
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, initiated_via: 'cli')
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    result.value.reload
  end

  it 'lists each staff member left without a role' do
    run = nil

    expect { run = run_task }.to output(/second-store@example\.com holds no role/).to_stdout
    expect(run.tallies['without_role']).to eq(1)
  end

  it 'deletes nothing' do
    expect { run_task }.not_to change(Spree::RoleUser, :count)
    expect(role_less.reload.role_id).to be_nil
  end

  it 'leaves staff who hold a role out of the list' do
    Spree.admin_user_class.create!(
      password: 'secret123',
      first_name: 'Ada',
      last_name: 'Admin',
      email: 'first-store@example.com'
    ).tap { |admin| Spree::RoleUser.create!(user: admin, role: Spree::Role.default_admin_role) }

    expect { run_task }.not_to output(/first-store@example\.com/).to_stdout
  end

  it 'logs instead of printing outside the CLI' do
    allow(Rails.logger).to receive(:info).and_call_original

    expect { described_class.new.process(role_less) }.not_to output.to_stdout
    expect(Rails.logger).to have_received(:info).with(/second-store@example\.com holds no role/)
  end
end
