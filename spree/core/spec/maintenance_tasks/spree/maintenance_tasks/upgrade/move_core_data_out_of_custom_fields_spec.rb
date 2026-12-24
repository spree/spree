require 'spec_helper'

RSpec.describe Spree::MaintenanceTasks::Upgrade::MoveCoreDataOutOfCustomFields do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let(:payment) do
    Spree::Payment.create!(
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      amount: 45.75,
      response_code: 'BGS-1',
      order: order
    )
  end
  let(:media) { Spree::Media.create!(attachment: attachable_fixture('thinking-cat.jpg')) }

  # What 6.0 wrote: definitions created on first use, values in custom fields.
  before do
    payment.set_custom_field('gateway.processing_errors', [{ message: 'Card declined' }].to_json)
    media.set_custom_field('external.url', 'https://cdn.example.com/shirt.png')
  end

  def run_task(dry_run: false)
    result = Spree::MaintenanceTasks::Start.call(task_name: described_class.name, dry_run: dry_run, initiated_via: 'cli')
    Spree::MaintenanceTasks::RunJob.perform_now(result.value.id)
    result.value.reload
  end

  it 'moves gateway errors to payment metadata and source addresses to the media column' do
    run = run_task

    expect(payment.reload.metadata['gateway_processing_errors']).to eq([{ 'message' => 'Card declined' }])
    expect(media.reload.read_attribute(:external_url)).to eq('https://cdn.example.com/shirt.png')
    expect(run.tallies).to include('gateway_errors_moved' => 1, 'external_urls_moved' => 1, 'definitions_deleted' => 2)
  end

  it 'deletes the values and the definitions Spree created' do
    run_task

    expect(Spree::CustomField.count).to eq(0)
    expect(Spree::CustomFieldDefinition.where(namespace: %w[gateway external])).to be_empty
  end

  it 'leaves the merchant\'s own custom fields alone' do
    definition = Spree::CustomFieldDefinition.create!(
      label: 'Custom Field',
      field_type: 'Spree::CustomFields::ShortText',
      storefront_visible: true,
      namespace: 'custom',
      key: 'alt_source',
      resource_type: 'Spree::Media'
    )
    media.set_custom_field(definition, 'studio')

    run_task

    expect(media.reload.get_custom_field('custom.alt_source').value).to eq('studio')
  end

  it 'puts errors recorded since the update after the ones it moves' do
    payment.add_gateway_processing_error('Expired card')

    run_task

    expect(payment.reload.gateway_processing_error_messages).to eq(['Card declined', 'Expired card'])
  end

  it 'keeps an error it cannot read as the message itself' do
    Spree::CustomField.where(resource: payment).update_all(value: 'Card declined by issuer')

    run_task

    expect(payment.reload.gateway_processing_error_messages).to eq(['Card declined by issuer'])
  end

  it 'keeps an address the file was given since the update' do
    media.update_columns(external_url: 'https://cdn.example.com/new.png')

    run_task

    expect(media.reload.read_attribute(:external_url)).to eq('https://cdn.example.com/new.png')
    expect(Spree::CustomField.count).to eq(0)
  end

  it 'moves an address of any length' do
    long_url = "https://cdn.example.com/#{'a' * 5_000}.png"
    Spree::CustomField.where(resource: media).update_all(value: long_url)

    run_task

    expect(media.reload.read_attribute(:external_url)).to eq(long_url)
  end

  it 'deletes a value whose record is gone' do
    Spree::Media.where(id: media.id).delete_all

    run = run_task

    expect(Spree::CustomField.count).to eq(0)
    expect(run.tallies).to include('without_a_record' => 1)
  end

  it 'changes nothing on a second run' do
    run_task

    expect { run_task }.not_to(change { [payment.reload.metadata, media.reload.read_attribute(:external_url)] })
  end

  it 'reports without writing in a dry run' do
    run = run_task(dry_run: true)

    expect(payment.reload.metadata).not_to have_key('gateway_processing_errors')
    expect(Spree::CustomField.count).to eq(2)
    expect(run.tallies).to include('would_be_gateway_errors_moved' => 1, 'would_be_external_urls_moved' => 1)
  end

  it 'says in a dry run which values have no record left' do
    Spree::Media.where(id: media.id).delete_all

    expect(run_task(dry_run: true).tallies).to include('would_be_without_a_record' => 1, 'would_be_gateway_errors_moved' => 1)
  end
end
