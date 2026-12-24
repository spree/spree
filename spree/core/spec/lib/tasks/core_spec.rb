require 'spec_helper'

describe 'core:activate_products' do
  use_record_fixtures :catalog

  include_context 'rake'

  let(:product) { spree_products(:shirt) }

  describe '#prerequisites' do
    it { expect(subject.prerequisites).to include('environment') }
  end

  it 'draft, make_active_at in the past -> active' do
    product.update(status: 'draft', make_active_at: 1.day.ago)
    subject.invoke
    expect(product.reload.status).to eq('active')
  end

  it 'draft, make_active_at in the future -> draft' do
    product.update(status: 'draft', make_active_at: 1.day.from_now)
    subject.invoke
    expect(product.reload.status).to eq('draft')
  end

  it 'archived, make_active_at in the past -> archived' do
    product.update(status: 'archived', make_active_at: 1.day.ago)
    subject.invoke
    expect(product.reload.status).to eq('archived')
  end

  it 'archived, make_active_at in the future -> archived' do
    product.update(status: 'archived', make_active_at: 1.day.from_now)
    subject.invoke
    expect(product.reload.status).to eq('archived')
  end
end

describe 'core:migrate_newsletter_subscribers' do
  use_record_fixtures :catalog

  include_context 'rake'

  before { allow_any_instance_of(Spree.customer_class).to receive(:sync_newsletter_subscription_with_marketing_consent) }

  let!(:user) do
    Spree.customer_class.create!(
      email: 'customer1@example.com',
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      accepts_email_marketing: true
    )
  end
  let(:conflicted_user) do
    Spree.customer_class.create!(
      email: 'customer2@example.com',
      password: 'secret123',
      first_name: 'Jane',
      last_name: 'Doe',
      accepts_email_marketing: true
    )
  end

  before do
    Array.new(5) do
      Spree.customer_class.create!(email: "customer#{SecureRandom.hex(3)}@example.com", password: 'secret123', first_name: 'Jane', last_name: 'Doe',
                                   accepts_email_marketing: true)
    end
    Array.new(5) do
      Spree.customer_class.create!(email: "customer#{SecureRandom.hex(3)}@example.com", password: 'secret123', first_name: 'Jane', last_name: 'Doe',
                                   accepts_email_marketing: false)
    end
    Spree::NewsletterSubscriber.create!(email: conflicted_user.email, customer: conflicted_user, verified_at: Time.current)
  end

  it 'migrates newsletter subscribers' do
    subject.invoke

    expect(Spree::NewsletterSubscriber.unverified.count).to eq(0)
    expect(Spree::NewsletterSubscriber.verified.count).to eq(7)
    expect(Spree::NewsletterSubscriber.find_by(customer: user).attributes).to include(
      'email' => user.email,
      'customer_id' => user.id,
      'verified_at' => user.updated_at,
      'verification_token' => nil,
      'updated_at' => kind_of(ActiveSupport::TimeWithZone),
      'created_at' => kind_of(ActiveSupport::TimeWithZone)
    )
  end

  it 'does not duplicate subscribers when run again' do
    subject.invoke
    subject.reenable

    expect { subject.invoke }.not_to change(Spree::NewsletterSubscriber, :count)
  end
end

describe 'core:archive_products' do
  use_record_fixtures :catalog

  include_context 'rake'

  let(:product) { spree_products(:shirt) }

  describe '#prerequisites' do
    it { expect(subject.prerequisites).to include('environment') }
  end

  it 'draft, discontinue_on in the past -> archived' do
    product.update_columns(status: 'draft', discontinue_on: 1.day.ago)
    subject.invoke
    expect(product.reload.status).to eq('archived')
  end

  it 'draft, discontinue_on in the future -> draft' do
    product.update_columns(status: 'draft', discontinue_on: 1.day.from_now)
    subject.invoke
    expect(product.reload.status).to eq('draft')
  end

  it 'active, discontinue_on in the past -> archived' do
    product.update_columns(status: 'active', discontinue_on: 1.day.ago)
    subject.invoke
    expect(product.reload.status).to eq('archived')
  end

  it 'active, discontinue_on in the future -> active' do
    product.update_columns(status: 'active', discontinue_on: 1.day.from_now)
    subject.invoke
    expect(product.reload.status).to eq('active')
  end
end
