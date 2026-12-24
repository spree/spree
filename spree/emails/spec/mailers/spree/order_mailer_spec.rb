require 'spec_helper'
require 'email_spec'

describe Spree::OrderMailer, type: :mailer do
  use_record_fixtures

  include EmailSpec::Helpers
  include EmailSpec::Matchers

  let!(:store) { @default_store }
  let(:second_store) do
    Spree::Store.create!(
      code: 'other-1',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP',
      name: 'Second Store',
      url: 'other.example.com',
      default_locale: 'en'
    )
  end

  let(:order) do
    order = spree_orders(:placed).tap { |order| order.update!(email: 'test@example.com') }
    product = spree_products(:shirt).tap { |record| record.update!(name: %(The "BEST" product)) }
    variant = Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
    line_item = Spree::LineItem.create!(variant: variant, order: order, quantity: 1, price: 4.99)
    allow(product).to receive_messages(default_variant: variant)
    allow(order).to receive_messages(line_items: [line_item])
    allow(order).to receive_messages(store: store)
    order
  end

  let(:second_order) do
    order = spree_orders(:other_placed).tap do |order|
      order.update_columns(
        email: 'test2@example.com',
        store_id: second_store.id,
        channel_id: second_store.default_channel.id,
        market_id: second_store.default_market.id
      )
    end
    product = spree_products(:cap).tap { |record| record.update!(name: %(The "BESTEST" product)) }
    variant = Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
    store = second_store
    line_item = Spree::LineItem.create!(variant: variant, order: order, quantity: 1, price: 4.99)
    allow(product).to receive_messages(default_variant: variant)
    allow(order).to receive_messages(line_items: [line_item])
    allow(order).to receive_messages(store: store)
    order
  end

  context ':from not set explicitly' do
    it 'uses store mail from address' do
      message = described_class.confirm_email(order)
      expect(message.from).to eq([store.mail_from_address])
      message = described_class.cancel_email(order)
      expect(message.from).to eq([store.mail_from_address])
    end
  end

  context ':reply_to not set explicitly' do
    it 'uses store customer support email' do
      message = described_class.confirm_email(order)
      expect(message.reply_to).to eq([store.customer_support_email])
      message = described_class.cancel_email(order)
      expect(message.reply_to).to eq([store.customer_support_email])
    end
  end

  it "doesn't aggressively escape double quotes in confirmation body" do
    confirmation_email = described_class.confirm_email(order)
    expect(confirmation_email.body).not_to include('&quot;')
  end

  # Cheap differentiation: the reference the buyer's accounting reconciles
  # against, on the document they actually keep.
  context 'when the buyer supplied a purchase order number' do
    before { order.update!(po_number: 'PO-4471') }

    it 'renders it in both parts of the confirmation' do
      message = described_class.confirm_email(order)

      expect(message.html_part.body.to_s).to include('PO-4471')
      expect(message.text_part.body.to_s).to include('PO-4471')
    end

    it 'renders it on the cancellation too' do
      message = described_class.cancel_email(order)

      expect(message.html_part.body.to_s).to include('PO-4471')
      expect(message.text_part.body.to_s).to include('PO-4471')
    end
  end

  it 'says nothing about a purchase order when the buyer gave none' do
    message = described_class.confirm_email(order)

    expect(message.html_part.body.to_s).not_to include('PO Number')
    expect(message.text_part.body.to_s).not_to include('PO Number')
  end

  context 'when the order is collected from a pickup location' do
    let(:pickup_location) do
      Spree::StockLocation.create!(
        store: store,
        name: 'Pickup counter',
        address1: '12 Market Street',
        address2: 'Unit 4B',
        city: 'Brooklyn',
        country_code: 'US',
        zipcode: '11201',
        pickup_enabled: true,
        pickup_instructions: 'Ring the bell at the side door.'
      )
    end

    before do
      fulfillment = order.fulfillments.first
      fulfillment.update_columns(stock_location_id: pickup_location.id)
      fulfillment.delivery_rates.update_all(selected: false)
      fulfillment.delivery_rates.create!(delivery_method: Spree::DeliveryMethod.create!(
        fulfillment_provider: 'Spree::FulfillmentProvider::Pickup',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 0),
        name: 'Store Pickup'
      ),
                                         cost: 0, selected: true)
    end

    it 'names the location, its address and the collection instructions in both parts' do
      message = described_class.confirm_email(order)

      [message.html_part, message.text_part].each do |part|
        body = part.body.to_s
        expect(body).to include('Pickup location', 'Pickup counter', '12 Market Street', 'Unit 4B', 'Brooklyn 11201',
                                'Ring the bell at the side door.')
      end
    end

    it 'names a region typed as free text when the location has no coded state' do
      pickup_location.update_columns(state_name: 'Kings County')

      message = described_class.confirm_email(order)

      [message.html_part, message.text_part].each do |part|
        expect(part.body.to_s).to include('Brooklyn, Kings County 11201')
      end
    end

    context 'when it ships to the chosen counter from a warehouse without pickup' do
      let(:counter) do
        Spree::StockLocation.create!(
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: store,
          name: 'Brooklyn counter',
          address1: '9 Front Street',
          pickup_enabled: true,
          pickup_stock_policy: 'any'
        )
      end

      before do
        pickup_location.update!(name: 'Back warehouse', pickup_enabled: false)
        order.update_columns(preferred_stock_location_id: counter.id)
        order.fulfillments.reset
      end

      it 'names the counter the customer chose, not the warehouse it ships from' do
        message = described_class.confirm_email(order)

        [message.html_part, message.text_part].each do |part|
          body = part.body.to_s
          expect(body).to include('Pickup location', 'Brooklyn counter', '9 Front Street')
          expect(body).not_to include('Back warehouse')
        end
      end
    end

    it 'names no location when the origin is not a pickup counter and none was chosen' do
      pickup_location.update!(name: 'Back warehouse', pickup_enabled: false)

      expect(described_class.confirm_email(order).html_part.body.to_s).not_to include('Pickup location', 'Back warehouse')
    end

    it 'leaves out a canceled pickup' do
      order.fulfillments.first.update_columns(status: 'canceled')

      expect(described_class.confirm_email(order).html_part.body.to_s).not_to include('Pickup location')
    end
  end

  it 'names no pickup location when the order is shipped' do
    message = described_class.confirm_email(order)

    expect(message.html_part.body.to_s).not_to include('Pickup location')
    expect(message.text_part.body.to_s).not_to include('Pickup location')
  end

  it 'confirm_email accepts an order id as an alternative to an Order object' do
    expect(Spree::Order).to receive(:find).with(order.id).and_return(order)
    expect do
      described_class.confirm_email(order.id).body
    end.not_to raise_error
  end

  it 'cancel_email accepts an order id as an alternative to an Order object' do
    expect(Spree::Order).to receive(:find).with(order.id).and_return(order)
    expect do
      described_class.cancel_email(order.id).body
    end.not_to raise_error
  end

  context 'store_owner_notification_email' do
    let(:notification_email) { described_class.store_owner_notification_email(order) }

    it 'accepts an order id as an alternative to an Order object' do
      expect(Spree::Order).to receive(:find).with(order.id).and_return(order)
      expect do
        described_class.store_owner_notification_email(order.id).body
      end.not_to raise_error
    end

    it 'has correct email recipient' do
      expect(notification_email.to).to include('store-owner@example.com')
    end

    it 'has correct subject line' do
      expect(notification_email.subject).to eq("#{store.name} received a new order")
    end

    it 'shows the correct heading in email body' do
      expect(notification_email).to have_body_text('New Order Received')
    end

    it 'shows order details in email body' do
      expect(notification_email).to have_body_text('4.99')
    end
  end

  context 'when order does not have customer\'s name' do
    before { allow(order).to receive(:name).and_return nil }

    specify 'shows Hey Customer in confirm_email body' do
      confirmation_email = described_class.confirm_email(order)
      expect(confirmation_email).to have_body_text('Hey Customer')
    end

    specify 'shows Hey Customer in cancel_email body' do
      confirmation_email = described_class.cancel_email(order)
      expect(confirmation_email).to have_body_text('Hey Customer')
    end
  end

  context 'when order has customer\'s name' do
    before { allow(order).to receive(:name).and_return('Test User') }

    specify 'shows order\'s user name in confirm_email body' do
      confirmation_email = described_class.confirm_email(order)
      expect(confirmation_email).to have_body_text('Hey Test User')
    end

    specify 'shows order\'s user name in cancel_email body' do
      confirmation_email = described_class.cancel_email(order)
      expect(confirmation_email).to have_body_text('Hey Test User')
    end
  end

  context 'shows manual discounts and fees in emails' do
    before do
      line_item = order.line_items.first
      order.discounts.create!(line_item: line_item, amount: -2, kind: 'manual', label: 'Loyal Customer Discount')
      order.fees.create!(amount: 3, kind: 'handling', label: 'Handling Fee')
    end

    let!(:confirmation_email) { described_class.confirm_email(order) }
    let!(:cancel_email) { described_class.cancel_email(order) }

    specify do
      expect(confirmation_email).to have_body_text('Loyal Customer Discount')
      expect(confirmation_email).to have_body_text('Handling Fee')
    end

    specify do
      expect(cancel_email).to have_body_text('Loyal Customer Discount')
    end
  end

  context 'when a promotion makes shipping free' do
    before do
      fulfillment = order.fulfillments.first
      fulfillment.update_columns(cost: 5, discount_total: -5)
      order.discounts.create!(fulfillment: fulfillment, amount: -5, kind: 'promotion', label: 'Free Shipping')
    end

    it 'shows the shipping cost before the discount, so the lines add up to the total' do
      body = described_class.confirm_email(order).text_part.body.to_s

      expect(body).to match(/Free Shipping -\$5\.00/)
      expect(body).to match(/#{I18n.t('spree.shipping')} .*\$5\.00/)
      expect(body).not_to match(/#{I18n.t('spree.shipping')} .*\$0\.00/)
    end
  end

  context 'when store credit pays part of the order' do
    before do
      order.update_columns(item_total: 40, delivery_total: 5, additional_tax_total: 0, total: 45)
      order.fulfillments.first.update_columns(cost: 5)
      store_credit = Spree::StoreCredit.create!(
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        amount: 10,
        store: store,
        customer: order.customer
      )
      pay_with(store_credit)
      Spree::Payment.create!(payment_method: spree_payment_methods(:manual), order: order, amount: 35)
    end

    def pay_with(store_credit)
      Spree::Payment.create!(
        order: order,
        amount: 10,
        source: store_credit,
        payment_method: Spree::PaymentMethod::StoreCredit.first || Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit', auto_capture: true)
      )
    end

    def row(label, value)
      /#{Regexp.escape(label)}\s*#{Regexp.escape(value)}/
    end

    def summary_texts
      email = described_class.confirm_email(order)
      [email.text_part.body.to_s, email.html_part.body.to_s].map { |body| ActionView::Base.full_sanitizer.sanitize(body).squish }
    end

    it 'shows the store credit line, so the lines add up to the total' do
      summary_texts.each do |text|
        expect(text).to match(row(I18n.t('spree.order_mailer.subtotal'), '$40.00'))
        expect(text).to match(/#{Regexp.escape(I18n.t('spree.shipping'))}[^$]*\$5\.00/)
        expect(text).to match(row(I18n.t('spree.store_credit_name'), '-$10.00'))
        expect(text).to match(row(I18n.t('spree.order_mailer.total'), '$35.00'))
      end
    end

    # A gift card is redeemed as store credit, but an order takes either a
    # gift card or store credit, never both.
    context 'when a gift card pays instead' do
      before do
        order.payments.store_credits.each(&:invalidate!)
        gift_card = Spree::GiftCard.create!(amount: 10, store: store)
        gift_card_credit = Spree::StoreCredit.create!(
          currency: 'USD',
          created_by: spree_admin_users(:admin),
          amount: 10,
          store: store,
          customer: order.customer,
          originator: gift_card
        )
        pay_with(gift_card_credit)
        order.update_columns(gift_card_id: gift_card.id)
      end

      it 'shows only the gift card line, so it is not taken off twice' do
        summary_texts.each do |text|
          expect(text).to match(row(I18n.t('spree.gift_card'), '-$10.00'))
          expect(text).not_to include(I18n.t('spree.store_credit_name'))
          expect(text).to match(row(I18n.t('spree.order_mailer.total'), '$35.00'))
        end
      end
    end
  end

  context 'displays unit costs from line item' do
    # Regression test for #2772

    # Tests mailer view spree/order_mailer/confirm_email.text.erb
    specify do
      confirmation_email = described_class.confirm_email(order)
      expect(confirmation_email).to have_body_text('4.99')
      expect(confirmation_email).not_to have_body_text('5.00')
    end

    # Tests mailer view spree/order_mailer/cancel_email.text.erb
    specify do
      cancel_email = described_class.cancel_email(order)
      expect(cancel_email).to have_body_text('4.99')
      expect(cancel_email).not_to have_body_text('5.00')
    end
  end

  context 'emails must be translatable' do
    context 'pt-BR locale' do
      before do
        I18n.enforce_available_locales = false
        pt_br_confirm_mail = { spree: { order_mailer: { confirm_email: { dear_customer: 'Caro Cliente,' } } } }
        pt_br_cancel_mail = { spree: { order_mailer: { cancel_email: { order_summary_canceled: 'Resumo da Pedido [CANCELADA]' } } } }
        I18n.backend.store_translations :'pt-BR', pt_br_confirm_mail
        I18n.backend.store_translations :'pt-BR', pt_br_cancel_mail

        I18n.backend.store_translations :'pt-BR', {
          spree: {
            default_post_categories: {
              articles: 'Artigos',
              news: 'Notícias',
              resources: 'Recursos'
            }
          }
        }
      end

      after do
        I18n.enforce_available_locales = true
      end

      shared_examples 'translates emails' do
        context 'confirm_email' do
          specify do
            confirmation_email = described_class.confirm_email(order)
            expect(confirmation_email).to have_body_text('Caro Cliente,')
          end
        end

        context 'cancel_email' do
          specify do
            cancel_email = described_class.cancel_email(order)
            expect(cancel_email).to have_body_text('Resumo da Pedido [CANCELADA]')
          end
        end
      end

      context 'via I18n' do
        before do
          # We need to create the order record before changing locales for translations
          # Since I18n.default_locale is "en" in specs
          order

          I18n.locale = :'pt-BR'
          store.default_market.update!(default_locale: 'pt-BR', supported_locales: 'en,pt-BR')
          order.update_column(:locale, 'pt-BR')
        end

        after do
          I18n.locale = :en
        end

        it_behaves_like 'translates emails'
      end

      context 'via Store locale' do
        before do
          order
          order.store.default_market.update!(default_locale: 'pt-BR', supported_locales: 'en,pt-BR')
          order.update_column(:locale, 'pt-BR')
        end

        after do
          I18n.locale = :en
        end

        it_behaves_like 'translates emails'
      end
    end
  end

  context 'uses order locale for emails' do
    before do
      I18n.enforce_available_locales = false
      pt_br_confirm_mail = { spree: { order_mailer: { confirm_email: { dear_customer: 'Caro Cliente,' } } } }
      pt_br_cancel_mail = { spree: { order_mailer: { cancel_email: { order_summary_canceled: 'Resumo da Pedido [CANCELADA]' } } } }
      I18n.backend.store_translations :'pt-BR', pt_br_confirm_mail
      I18n.backend.store_translations :'pt-BR', pt_br_cancel_mail

      I18n.backend.store_translations :'pt-BR', {
        spree: {
          default_post_categories: {
            articles: 'Artigos',
            news: 'Notícias',
            resources: 'Recursos'
          }
        }
      }

      # Store stays with default_locale 'en', but order has locale 'pt-BR'
      order
      order.update_column(:locale, 'pt-BR')
    end

    after do
      I18n.enforce_available_locales = true
      I18n.locale = :en
    end

    it 'sends confirm_email in order locale' do
      confirmation_email = described_class.confirm_email(order)
      expect(confirmation_email).to have_body_text('Caro Cliente,')
    end

    it 'sends cancel_email in order locale' do
      cancel_email = described_class.cancel_email(order)
      expect(cancel_email).to have_body_text('Resumo da Pedido [CANCELADA]')
    end

    it 'translates the subject in the order locale' do
      I18n.backend.store_translations :'pt-BR', {
        spree: { order_mailer: { confirm_email: { subject: 'Confirmação do Pedido' } } }
      }
      confirmation_email = described_class.confirm_email(order)
      expect(confirmation_email.subject).to include('Confirmação do Pedido')
    end
  end

  # https://github.com/spree/spree/issues/15257 — a store written in Dutch sent
  # its emails with a blank product name and its options as ": , :", because mail jobs read the base columns as the application's
  # default locale rather than the language the store's content is written in.
  context "when the store's content is written in a locale other than the application's" do
    # A store of its own: the shared default store memoizes its supported
    # locales, which an earlier example may already have read.
    let(:dutch_store) do
      created = Spree::Store.create!(
        code: 'other-2',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        name: 'Dutch Store',
        url: 'nl.example.com'
      )
      created.default_market.update!(default_locale: 'nl', supported_locales: 'nl')
      Spree::Store.find(created.id)
    end

    let(:dutch_order) do
      kleur = Spree::OptionType.create!(store: dutch_store, name: 'kleur', label: 'Kleur', position: 1)
      formaat = Spree::OptionType.create!(store: dutch_store, name: 'formaat', label: 'Formaat', position: 2)
      product = Spree::Product.create!(
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        name: 'Template binder',
        store: dutch_store,
        option_types: [kleur, formaat]
      )
      variant = Spree::Variant.create!(
        sku: 'SKU-2',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        track_inventory: false,
        option_values: [
          Spree::OptionValue.create!(option_type: kleur, name: 'donker-blauw', label: 'Donker blauw'),
          Spree::OptionValue.create!(option_type: formaat, name: '4-pocket', label: '4-Pocket')
        ]
      )

      order = spree_orders(:placed)
      order.update_columns(
        email: 'klant@example.com',
        locale: 'nl',
        store_id: dutch_store.id,
        channel_id: dutch_store.default_channel.id,
        market_id: dutch_store.default_market.id
      )
      order.line_items.destroy_all
      Spree::LineItem.create!(variant: variant, order: order, quantity: 1, price: BigDecimal('12.50'))
      order.reload
    end

    it 'shows the product name and options with the default line item template' do
      body = email_body(described_class.confirm_email(dutch_order))

      expect(body).to include('Template binder')
      expect(body).to include('Kleur: Donker blauw, Formaat: 4-Pocket')
    end

    it "shows the product name and options with a store's localised line item template" do
      dutch_order # the template's locale must be one the store supports
      item_template = <<~LIQUID
        <mj-text>Artikel: <a href="{{ item.url }}" class="item_name">{{ item.name }}</a>
        {%- if item.options_text != blank -%}<p class="item_meta">{{ item.options_text }}</p>{%- endif -%}</mj-text>
      LIQUID
      Spree::EmailTemplate.create!(
        published_at: Time.current,
        store: dutch_store,
        key: 'spree/shared/line_item',
        locale: 'nl',
        subject: nil,
        base_subject: nil,
        body: item_template,
        base_body: item_template
      )

      body = email_body(described_class.confirm_email(dutch_order))

      expect(body).to include('Artikel:') # the store's template, not the default partial
      expect(body).to include('Template binder')
      expect(body).to include('Kleur: Donker blauw, Formaat: 4-Pocket')
      expect(body).not_to include(': , :')
    end
  end

  context 'locale is not leaked after sending' do
    before do
      I18n.enforce_available_locales = false
      order.update_column(:locale, 'pt-BR')
    end

    after { I18n.enforce_available_locales = true }

    it 'restores the previous I18n.locale' do
      I18n.locale = :en
      expect { described_class.confirm_email(order).message }.not_to change(I18n, :locale).from(:en)
    end
  end

  context 'confirm_email comes with data of the store where order was made' do
    it 'shows order store data' do
      confirmation_email = described_class.confirm_email(order)
      expect(confirmation_email.from).to include(store.mail_from_address)
      expect(confirmation_email.subject).to include(store.name)
    end

    it 'shows order store data #2' do
      confirmation_email = described_class.confirm_email(second_order)
      expect(confirmation_email.from).to include(second_store.mail_from_address)
      expect(confirmation_email.subject).to include(second_store.name)
    end
  end

  context 'emails contain only urls of the store where the order was made' do
    it 'shows proper host url in email content' do
      ActionMailer::Base.default_url_options = { host: 'localhost' }
      described_class.confirm_email(order).deliver_now
      expect(ActionMailer::Base.default_url_options[:host]).to eq(order.store.storefront_url)
    end

    it 'shows proper host url in email content #2' do
      described_class.confirm_email(second_order).deliver_now
      expect(ActionMailer::Base.default_url_options[:host]).to eq(second_order.store.storefront_url)
    end

  end

  describe '#payment_link_email' do
    let(:payment_link_email) { described_class.payment_link_email(order_for_payment.id) }

    let(:order_for_payment) { spree_orders(:draft) }
    let(:payment_url) { "#{store.storefront_url.chomp('/')}/checkout/#{order_for_payment.token}/payment" }

    it 'sends an email with the cart checkout payment link' do
      expect(payment_link_email.from).to contain_exactly(store.mail_from_address)
      expect(payment_link_email.to).to contain_exactly(order_for_payment.email)
      expect(payment_link_email.subject).to eq("Payment link for order ##{order_for_payment.number}")
      expect(email_body(payment_link_email)).to include(payment_url)
    end
  end

  describe 'the order timeline', events: true do
    def emails
      order.activities.where(category: 'emails')
    end

    it 'records the confirmation and the cancellation once each has left' do
      described_class.confirm_email(order).deliver_now
      described_class.cancel_email(order).deliver_now

      expect(emails.pluck(:kind)).to contain_exactly('order.confirmation_sent', 'order.cancellation_sent')
    end

    it 'records nothing for the store owner’s notification' do
      described_class.store_owner_notification_email(order).deliver_now

      expect(emails).to be_empty
    end
  end
end
