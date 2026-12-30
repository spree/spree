# frozen_string_literal: true

require 'spec_helper'

# Every registered customer email asks the store whether to send it, so an
# integration that takes one over (Spree::Integration#replaced_customer_emails)
# actually stops it. A new customer email fails here until it has a trigger.
# Nothing in Spree sends the payment link email.
UNSENT_CUSTOMER_EMAILS = ['spree/order_mailer/payment_link_email'].freeze

RSpec.describe 'Customer email templates taken over by an integration' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:issuer) { Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH') }

  let(:replacing_class) do
    Class.new(Spree::Integration) do
      def self.name = 'TestIntegrations::EmailSender'

      preference :replaced, :array, of: :string, default: []

      def replaced_customer_emails = preferred_replaced
    end
  end

  def event(payload, metadata = {})
    double('Event', payload: payload, metadata: metadata, created_at: Time.current)
  end

  def completed_order
    spree_orders(:placed)
  end

  def order_with_downloads
    completed_order.tap do |order|
      line_item = order.line_items.first
      Spree::DigitalLink.create!(
        digital_asset: Spree::DigitalAsset.create!(attachment: attachable_fixture('thinking-cat.jpg'), variant: line_item.variant),
        line_item: line_item
      )
    end
  end

  def issued_gift_card
    product = spree_products(:shirt).tap { |product| product.update!(gift_card: true) }
    line_item = Spree::LineItem.create!(order: completed_order, variant: product.default_variant, quantity: 1, price: 50)
    Spree::GiftCard.create!(amount: 10, line_item: line_item, store: store)
  end

  def uploaded_invoice
    order = completed_order
    Spree::Invoice.create!(
      order: order,
      store: store,
      issuer: issuer,
      kind: 'invoice',
      source: 'uploaded',
      number: "INV-#{SecureRandom.hex(3)}",
      issued_on: Date.current,
      currency: 'USD',
      total: 100,
      file: { io: StringIO.new("%PDF-1.4\n%invoice\n%%EOF\n"), filename: 'invoice.pdf', content_type: 'application/pdf' }
    )
  end

  def received_return
    fulfillment_item = spree_fulfillment_items(:shipped)
    Spree::Return.create!(
      order: spree_orders(:shipped),
      store: store,
      stock_location: spree_stock_locations(:warehouse),
      status: 'received',
      approved_at: 1.day.ago,
      received_at: Time.current,
      return_line_items: [Spree::ReturnLineItem.new(
        fulfillment_item: fulfillment_item,
        line_item: fulfillment_item.line_item,
        variant: fulfillment_item.variant,
        quantity: 1,
        received_quantity: 1
      )]
    )
  end

  def refunded_return
    received_return.tap do |record|
      create_store_credit(customer: spree_customers(:jane), originator: record, amount: 10)
    end
  end

  def finished_access_request
    Spree::DataRequest.create!(kind: 'access', store: store, customer: spree_customers(:sam)).tap do |data_request|
      Spree::DataRequests::Fulfill.call(data_request: data_request)
    end.reload
  end

  # Template key => the ways Spree sends that email, each a lambda delivering it once.
  let(:triggers) do
    {
      'spree/order_mailer/confirm_email' => {
        'order.placed' => -> { Spree::OrderEmailSubscriber.new.send(:send_confirmation_email, event('id' => completed_order.prefixed_id)) },
        'order.resend_confirmation_email' => -> { Spree::OrderEmailSubscriber.new.send(:resend_confirmation_email, event('id' => completed_order.prefixed_id)) }
      },
      'spree/order_mailer/cancel_email' => {
        'order.canceled' => -> { Spree::OrderEmailSubscriber.new.send(:send_cancel_email, event('id' => completed_order.prefixed_id)) }
      },
      'spree/order_mailer/lookup_email' => {
        'order.lookup_requested' => -> { Spree::OrderEmailSubscriber.new.send(:send_lookup_email, event('id' => completed_order.prefixed_id)) }
      },
      'spree/order_group_mailer/confirm_email' => {
        'order_group.completed' => lambda {
          Spree::OrderGroupEmailSubscriber.new.send(:send_confirmation_email, event('id' => Spree::OrderGroup.create!(
            customer: spree_customers(:ana),
            currency: 'USD',
            email: 'buyer@example.com',
            store: store
          ).prefixed_id))
        },
        'order_group.resend_confirmation_email' => lambda {
          Spree::OrderGroupEmailSubscriber.new.send(:resend_confirmation_email, event('id' => Spree::OrderGroup.create!(
            customer: spree_customers(:lee),
            currency: 'USD',
            email: 'buyer@example.com',
            store: store
          ).prefixed_id))
        }
      },
      'spree/fulfillment_mailer/fulfilled_email' => {
        'fulfillment.fulfilled' => lambda {
          Spree::FulfillmentEmailSubscriber.new.send(:send_fulfilled_email, event('id' => completed_order.fulfillments.first.prefixed_id))
        }
      },
      'spree/fulfillment_mailer/delivered_email' => {
        'fulfillment.delivered' => lambda {
          Spree::FulfillmentEmailSubscriber.new.send(:send_delivered_email, event('id' => completed_order.fulfillments.first.prefixed_id))
        }
      },
      'spree/gift_card_mailer/issued_email' => {
        'gift_card.issued' => -> { Spree::GiftCardEmailSubscriber.new.handle(event('id' => issued_gift_card.prefixed_id)) }
      },
      'spree/invoice_mailer/invoice_email' => {
        'invoice.created' => -> { Spree::InvoiceEmailSubscriber.new.deliver_new(event('id' => uploaded_invoice.prefixed_id)) },
        'invoice.delivery_requested' => -> { Spree::InvoiceEmailSubscriber.new.deliver_again(event('id' => uploaded_invoice.prefixed_id)) }
      },
      'spree/return_mailer/refunded_email' => {
        'return.refund_completed' => -> { Spree::ReturnEmailSubscriber.new.send(:send_refunded_email, event('id' => refunded_return.prefixed_id)) }
      },
      'spree/return_mailer/requested_email' => {
        'return.requested' => -> { Spree::ReturnEmailSubscriber.new.send(:send_requested_email, event('id' => received_return.prefixed_id)) }
      },
      'spree/return_mailer/approved_email' => {
        'return.approved' => -> { Spree::ReturnEmailSubscriber.new.send(:send_approved_email, event('id' => received_return.prefixed_id)) }
      },
      'spree/exchange_mailer/requested_email' => {
        'exchange.requested' => lambda {
          Spree::ExchangeEmailSubscriber.new.send(:send_requested_email, event('id' => create_exchange(order: spree_orders(:shipped)).prefixed_id))
        }
      },
      'spree/exchange_mailer/approved_email' => {
        'exchange.approved' => lambda {
          Spree::ExchangeEmailSubscriber.new.send(:send_approved_email, event('id' => create_exchange(order: spree_orders(:shipped)).prefixed_id))
        }
      },
      'spree/digital_asset_mailer/files_ready_email' => {
        'order.placed' => lambda {
          Spree::DigitalAssetEmailSubscriber.new.send(:send_files_ready_email, event('id' => order_with_downloads.prefixed_id))
        },
        'order.resend_digital_links_email' => -> { Spree::DigitalAssetEmailSubscriber.new.send(:resend_files_ready_email, event('id' => order_with_downloads.prefixed_id)) }
      },
      'spree/customer_mailer/password_reset_email' => {
        'customer.password_reset_requested' => lambda {
          Spree::CustomerEmailSubscriber.new.handle(
            event('email' => create_customer(
              email: "customer#{SecureRandom.hex(3)}@example.com"
            ).email, 'reset_token' => 'token', 'store_id' => store.prefixed_id)
          )
        }
      },
      'spree/customer_mailer/data_export_email' => {
        'data_request.completed' => -> { Spree::DataRequestEmailSubscriber.new.handle(event('id' => finished_access_request.prefixed_id)) }
      },
      'spree/customer_mailer/data_request_confirmation_email' => {
        'data_request.confirmation_requested' => lambda {
          data_request = Spree::DataRequest.create!(
            status: 'awaiting_confirmation',
            kind: 'access',
            store: store,
            customer: spree_customers(:kim)
          )
          Spree::DataRequestConfirmationEmailSubscriber.new.handle(event('id' => data_request.prefixed_id, 'confirmation_token' => 'token'))
        }
      },
      'spree/customer_mailer/email_confirmation_email' => {
        'customer.email_confirmation_requested' => lambda {
          customer = spree_customers(:kim)
          Spree::CustomerEmailConfirmationSubscriber.new.handle(
            event('email' => customer.email, 'store_id' => store.prefixed_id, 'confirmation_token' => 'token')
          )
        }
      },
      'spree/newsletter_mailer/email_confirmation' => {
        'newsletter_subscriber.subscription_requested' => lambda {
          Spree::NewsletterSubscriberEmailSubscriber.new.handle(event('id' => Spree::NewsletterSubscriber.create!(
            email: "reader#{SecureRandom.hex(3)}@example.com",
            store: store
          ).prefixed_id))
        }
      },
      'spree/company_mailer/invitation_email' => {
        'company_invitation.created' => lambda {
          invitation = Spree::CompanyInvitation.create!(
            email: "colleague#{SecureRandom.hex(3)}@example.com",
            company: Spree::Company.create!(name: "Acme Corp #{SecureRandom.hex(3)}", store: store)
          )
          Spree::CompanyEmailSubscriber.new.send(:send_invitation_email, event('id' => invitation.prefixed_id))
        }
      },
      'spree/company_mailer/approved_email' => {
        'company.approved' => lambda {
          company = Spree::Company.create!(name: 'Acme Trading', store: store, registered_by: spree_customers(:jane))
          Spree::CompanyEmailSubscriber.new.send(:send_approved_email, event('id' => company.prefixed_id))
        }
      }
    }
  end

  let(:registered_keys) { Spree.editable_email_templates.emails.map(&:key) - UNSENT_CUSTOMER_EMAILS }

  before do
    stub_const('TestIntegrations::EmailSender', replacing_class)
    allow(Spree).to receive(:integrations).and_return(['TestIntegrations::EmailSender'])
    # Subscribers reload the store, so the predicate is stubbed on every instance.
    allow_any_instance_of(Spree::Store).to receive(:prefers_send_consumer_transactional_emails?).and_return(true)
  end

  it 'has a trigger for every registered customer email' do
    expect(triggers.keys).to match_array(registered_keys)
  end

  Spree.editable_email_templates.emails.map(&:key).each do |template_key|
    next if UNSENT_CUSTOMER_EMAILS.include?(template_key)

    mailer = File.dirname(template_key).camelize.constantize
    mail_method = File.basename(template_key)

    describe template_key do
      it 'has at least one trigger' do
        expect(triggers.fetch(template_key)).not_to be_empty
      end

      it 'is sent while no integration takes it over' do
        triggers.fetch(template_key).each_value do |deliver|
          expect { deliver.call }.to have_enqueued_mail(mailer, mail_method)
        end
      end

      it 'is not sent while an active integration takes it over' do
        TestIntegrations::EmailSender.create!(store: store, active: true, preferred_replaced: [template_key])

        triggers.fetch(template_key).each_value do |deliver|
          expect { deliver.call }.not_to have_enqueued_mail(mailer, mail_method)
        end
      end
    end
  end
end
