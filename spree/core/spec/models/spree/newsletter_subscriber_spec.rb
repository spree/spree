require 'spec_helper'

describe Spree::NewsletterSubscriber, type: :model, newsletter: true do
  use_record_fixtures

  subject(:subscriber) { Spree::NewsletterSubscriber.new(email: email) }

  let(:email) { 'joe#example.com' }

  let(:new_record) { Spree::NewsletterSubscriber.new(email: 'reader@example.com') }

  it_behaves_like 'lifecycle events'

  describe 'normalizations' do
    it 'strips whitespace and downcases the email' do
      expect(described_class.new(email: " ME@XYZ.COM\n").email).to eq('me@xyz.com')
    end

    it 'normalizes a blank email to nil' do
      expect(described_class.new(email: '').email).to be_nil
    end

    it 'normalizes a nil email to nil' do
      expect(described_class.new(email: nil).email).to be_nil
    end
  end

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
        existing_store = Spree::Store.create!(
          name: 'Other Store 1',
          code: 'other-1',
          url: 'other1.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP'
        )
        record = Spree::NewsletterSubscriber.new(email: 'reader3@example.com', store: existing_store)
        record.valid?
        expect(record.store).to eq(existing_store)
      end
    end
  end

  describe 'scopes' do
    let!(:verified_subscriber) { Spree::NewsletterSubscriber.create!(email: 'verified@example.com', verified_at: Time.current) }
    let!(:unverified_subscriber) { Spree::NewsletterSubscriber.create!(email: 'unverified@example.com') }

    describe 'verified' do
      it 'returns verified subscribers only' do
        expect(described_class.verified).to eq([verified_subscriber])
      end
    end

    describe 'unverified' do
      it 'returns unverified subscribers only' do
        expect(described_class.unverified).to eq([unverified_subscriber])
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

  describe 'verified?' do
    subject { subscriber.verified? }

    context 'when email is not verified' do
      let(:subscriber) { Spree::NewsletterSubscriber.create!(email: 'reader@example.com') }

      it { is_expected.to be_falsy }
    end

    context 'when email is verified' do
      let(:subscriber) { Spree::NewsletterSubscriber.create!(email: 'reader@example.com', verified_at: Time.current) }

      it { is_expected.to be_truthy }
    end
  end
end
