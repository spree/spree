require 'spec_helper'

RSpec.describe Spree::MaintenanceTasks::Upgrade::CreateAgenticChannels do
  let(:store) { @default_store }
  let(:default_channel) { store.default_channel }
  let(:published_at) { 1.day.ago.change(usec: 0) }
  let(:unpublished_at) { 1.month.from_now.change(usec: 0) }

  # A store from before 6.2, without the channel.
  before do
    store.agentic_channel.api_keys.each(&:revoke!)
    store.agentic_channel.destroy!
    store.reload
  end

  def run_task(dry_run: false)
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, dry_run: dry_run, initiated_via: 'cli')
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    store.reload
    result.value.reload
  end

  it 'is a step of the 6.1 to 6.2 upgrade' do
    manifest = YAML.load_file(Spree::Core::Engine.root.join('lib/spree/upgrades/6_1_to_6_2/manifest.yml'))

    expect(manifest['steps'].pluck('task_class')).to include(described_class.name)
  end

  it 'creates the channel and its key' do
    run = run_task

    channel = store.agentic_channel
    expect(channel).to have_attributes(name: 'Agentic')
    expect(store.agentic_api_key).to have_attributes(name: 'Agentic', server_side: false, channel: channel)
    expect(run.tallies).to include('created' => 1)
  end

  it "copies the default channel's publications with their dates, without events" do
    product = create(:product, store: store)
    default_channel.publish_records(Spree::Product, product.id, published_at: published_at, unpublished_at: unpublished_at)
    category = create(:category, store: store)
    collection = create(:collection, store: store)
    elsewhere = create(:product, store: store)
    Spree::ProductPublication.where(product_id: elsewhere.id).delete_all
    create(:channel, store: store).add_products(elsewhere.id)

    expect { perform_enqueued_jobs(only: Spree::Channels::CopyPublicationsJob) { run_task } }.
      not_to have_enqueued_job(Spree::Publications::AnnounceJob)

    channel = store.agentic_channel
    expect(product.reload.publication_for(channel)).to have_attributes(published_at: published_at, unpublished_at: unpublished_at)
    expect(category.reload.publication_for(channel)).to be_present
    expect(collection.reload.publication_for(channel)).to be_present
    expect(elsewhere.reload.publication_for(channel)).to be_nil
  end

  it 'skips a store that already has the channel, so a removed product stays removed' do
    product = create(:product, store: store)
    perform_enqueued_jobs(only: Spree::Channels::CopyPublicationsJob) { run_task }
    store.agentic_channel.remove_products(product.id)

    run = run_task

    expect(product.reload.publication_for(store.agentic_channel)).to be_nil
    expect(store.channels.where(code: 'agentic').count).to eq(1)
    expect(run.tallies).to include('skipped_channel_exists' => 1)
  end

  it 'gives agents what anonymous shoppers on the default channel see' do
    catalog = create(:catalog, store: store)
    default_channel.update!(default_catalog: catalog, preferred_storefront_access: 'prices_hidden', preferred_guest_checkout: false)

    run_task

    expect(store.agentic_channel).to have_attributes(default_catalog_id: catalog.id, preferred_storefront_access: 'prices_hidden',
                                                     preferred_guest_checkout: false)
  end

  it 'keeps the channel the store points at when its code was changed' do
    run_task
    channel = store.agentic_channel
    channel.update!(code: 'ai-agents', name: 'AI agents')

    run = run_task

    expect(store.agentic_channel).to eq(channel)
    expect(store.channels.exists?(code: 'agentic')).to be(false)
    expect(run.tallies).to include('skipped_channel_exists' => 1)
  end

  it "picks another code when one of the store's channels has agentic" do
    create(:channel, store: store, name: 'Agents', code: 'agentic')

    run_task

    expect(store.agentic_channel).to have_attributes(name: 'Agentic', code: 'agentic-2')
  end

  it 'changes nothing on a dry run' do
    run = run_task(dry_run: true)

    expect(store.channels.exists?(code: 'agentic')).to be(false)
    expect(run.tallies).to include('would_create' => 1)
  end

  it 'leaves a store unchanged when a step fails' do
    allow_any_instance_of(Spree::Channel).to receive(:ensure_publishable_api_key).and_raise(ActiveRecord::RecordInvalid)

    run_task

    expect(store.channels.exists?(code: 'agentic')).to be(false)
  end
end
