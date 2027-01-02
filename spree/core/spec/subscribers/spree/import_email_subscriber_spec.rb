# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::ImportEmailSubscriber do
  use_record_fixtures

  describe '.subscription_patterns' do
    it 'subscribes to import.completed' do
      expect(described_class.subscription_patterns).to include('import.completed')
    end
  end

  describe '.event_handlers' do
    it 'routes import.completed to send_import_done_email' do
      expect(described_class.event_handlers['import.completed']).to eq(:send_import_done_email)
    end
  end

  describe '#send_import_done_email' do
    let(:store) { @default_store }
    let(:user) { spree_admin_users(:admin) }
    let(:subscriber) { described_class.new }
    let(:import) { Spree::Imports::Products.create!(store: store, user: user, attachment: attachable_fixture('files/products_import.csv')) }

    def event_for(id)
      Spree::Event.new(name: 'import.completed', payload: { 'id' => id })
    end

    it 'delivers the import done email' do
      mail = double(deliver_later: true)
      expect(Spree::ImportMailer).to receive(:import_done).with(import).and_return(mail)

      subscriber.send_import_done_email(event_for(import.prefixed_id))
    end

    it 'does nothing when the id is missing' do
      expect(Spree::ImportMailer).not_to receive(:import_done)

      subscriber.send_import_done_email(event_for(nil))
    end

    it 'does nothing when the owner is gone' do
      import.update_columns(user_id: 0)

      expect(Spree::ImportMailer).not_to receive(:import_done)

      subscriber.send_import_done_email(event_for(import.prefixed_id))
    end
  end

  describe 'through the registered subscribers', events: true do
    let(:import) do
      Spree::Imports::Products.create!(
        store: @default_store,
        user: spree_admin_users(:admin),
        status: 'processing',
        attachment: attachable_fixture('files/products_import.csv')
      )
    end

    it 'emails the owner when the import completes' do
      perform_enqueued_jobs do
        expect { Spree::Imports::Complete.call(import: import) }.
          to change { ActionMailer::Base.deliveries.count }.by(1)
      end

      expect(ActionMailer::Base.deliveries.last.to).to eq([import.user.email])
    end
  end
end
