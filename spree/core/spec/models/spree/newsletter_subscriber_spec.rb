require 'spec_helper'

describe Spree::NewsletterSubscriber, type: :model, newsletter: true do
  use_record_fixtures

  let(:email) { 'joe#example.com' }

  let(:new_record) { Spree::NewsletterSubscriber.new(email: 'reader@example.com') }

  it_behaves_like 'lifecycle events'

  describe 'callbacks' do
    describe 'set_store' do
      let(:current_store) { spree_stores(:other) }

      before { allow(Spree::Current).to receive(:store).and_return(current_store) }

      it 'sets store from Spree::Current.store when store is not set' do
        record = Spree::NewsletterSubscriber.new(email: 'reader2@example.com', store: nil)
        record.valid?
        expect(record.store).to eq(current_store)
      end

      it 'does not override store when already set' do
        existing_store = create_store(name: 'Other Store 1', code: 'other-1', url: 'other1.example.com')
        record = Spree::NewsletterSubscriber.new(email: 'reader3@example.com', store: existing_store)
        record.valid?
        expect(record.store).to eq(existing_store)
      end
    end
  end

  describe 'subscribe' do
    let(:subscribe_service) { double(Spree::Newsletter::Subscribe) }

    context 'with user and store' do
      subject { described_class.subscribe(email: email, customer: user, store: store) }

      let(:user) { spree_customers(:jane) }
      let(:store) { spree_stores(:other) }

      before do
        allow(Spree::Newsletter::Subscribe).to receive(:new).with(email: email, current_user: user, current_store: store, redirect_url: nil).and_return(subscribe_service)
      end

      it 'calls subscribe service' do
        expect(subscribe_service).to receive(:call)

        subject
      end
    end

    context 'without user and store' do
      subject { described_class.subscribe(email: email) }

      let(:current_store) { spree_stores(:other) }

      before do
        allow(Spree::Current).to receive(:store).and_return(current_store)
        allow(Spree::Newsletter::Subscribe).to receive(:new).with(email: email, current_user: nil, current_store: current_store, redirect_url: nil).and_return(subscribe_service)
      end

      it 'calls subscribe service' do
        expect(subscribe_service).to receive(:call)

        subject
      end
    end
  end

  describe 'verify' do
    subject { described_class.verify(token: token) }

    context 'when subscriber is found' do
      let(:subscriber) { Spree::NewsletterSubscriber.create!(email: 'reader@example.com') }
      let(:token) { subscriber.verification_token }
      let(:verify_service) { double(Spree::Newsletter::Verify) }

      before do
        allow(Spree::Newsletter::Verify).to receive(:new).with(subscriber: kind_of(described_class)).and_return(verify_service)
      end

      it 'calls verify service' do
        expect(verify_service).to receive(:call)

        subject
      end
    end

    context 'when subscriber is not found' do
      let(:token) { 'invalid-token' }

      it 'returns ActiveRecord::RecordNotFound' do
        expect { subject }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end
  end
end
