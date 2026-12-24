require 'spec_helper'

describe Spree::Store, type: :model, without_global_store: true do
  use_record_fixtures

  before(:all) do
    Spree::Country.by_iso('US')
  end

  describe 'order number sequence start' do
    let(:store) { spree_stores(:other) }

    it 'can change while no number has been issued' do
      store.preferred_order_number_sequence_start = 10_001

      expect(store).to be_valid
    end

    it 'locks once the counter has issued a number' do
      Spree::NumberSequence.next_value(store: store, resource_type: 'order')
      store.preferred_order_number_sequence_start = 10_001

      expect(store).not_to be_valid
      expect(store.errors[:preferred_order_number_sequence_start]).to be_present
    end

    it 'accepts a save that does not change the start after numbering began' do
      Spree::NumberSequence.next_value(store: store, resource_type: 'order')
      store.name = 'Renamed'

      expect(store).to be_valid
    end
  end

  context 'Associations' do
    subject { spree_stores(:other) }

    describe '#products' do
      it { expect(subject.products).to contain_exactly(*spree_products(:elsewhere, :other_elsewhere)) }
    end
  end

  context 'Callbacks' do
    describe '#set_install_id' do
      it 'generates a UUID when the store is saved without one' do
        store = spree_stores(:other)
        store.save!

        expect(store.preferred_install_id).to match(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/)
      end

      it 'keeps an identifier the store already has' do
        store = Spree::Store.create!(
          name: 'Other Store 2',
          code: 'other-2',
          url: 'other2.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          preferred_install_id: 'already-persisted-id'
        )

        expect(store.reload.preferred_install_id).to eq('already-persisted-id')
      end
    end

    # Pinned: store provisioning (first-run setup, enterprise multi-tenant)
    # leans on the single-default invariant this callback maintains.
    describe '#ensure_default_exists_and_is_unique' do
      it 'demotes every other store when one is saved as default' do
        default_store = Spree::Store.create!(
          name: 'Other Store 3',
          code: 'other-3',
          url: 'other3.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: true
        )
        other_store = spree_stores(:other)

        other_store.update!(default: true)

        expect(other_store.reload).to be_default
        expect(default_store.reload).not_to be_default
      end

      it 'makes the first created store the default automatically' do
        # Rows created in other files' before(:all) blocks survive into this
        # example's transaction — clear them so "first store" is really first.
        Spree::Store.with_deleted.delete_all

        store = Spree::Store.create!(
          name: 'First Store',
          code: 'first',
          url: 'first.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD'
        )

        expect(store.reload).to be_default
      end
    end

    describe '#set_default_code' do
      context 'when no store exists yet' do
        before { Spree::Store.with_deleted.delete_all }

        it "sets the very first store's code to 'default'" do
          store = Spree::Store.new(
            url: 'other4.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP',
            name: 'Store',
            code: nil
          )

          expect { store.valid? }.to change(store, :code).from(nil).to('default')
        end
      end

      context 'when other stores exist' do
        before { spree_stores(:other) }

        it 'derives the code from the name' do
          store = Spree::Store.new(
            url: 'other5.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP',
            name: 'Fancy Shop',
            code: nil
          )

          expect { store.valid? }.to change(store, :code).from(nil).to('fancy-shop')
        end

        it 'suffixes the code until unique, counting soft-deleted stores' do
          Spree::Store.create!(
            url: 'other6.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP',
            name: 'Fancy Shop',
            code: 'fancy-shop'
          )
          Spree::Store.create!(
            url: 'other7.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP',
            name: 'Fancy Shop',
            code: 'fancy-shop-2'
          ).destroy

          store = Spree::Store.new(
            url: 'other8.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP',
            name: 'Fancy Shop',
            code: nil
          )
          store.valid?

          expect(store.code).to eq('fancy-shop-3')
        end
      end

      context 'when code is already set' do
        let(:store) do
          Spree::Store.new(
            url: 'other9.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP',
            name: 'Store',
            code: 'mycode'
          )
        end

        it 'does not change the code' do
          expect { store.valid? }.not_to change(store, :code)
        end
      end

      describe '#create_default_policies' do
        let(:store) do
          Spree::Store.new(
            name: 'Other Store 10',
            code: 'other-10',
            url: 'other10.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP'
          )
        end

        it 'creates default policies' do
          expect { store.save! }.to change(Spree::Policy, :count).by(4)

          expect(store.policies.count).to eq(4)
          expect(store.policies.pluck(:name)).to contain_exactly(
            I18n.t('spree.terms_of_service'),
            I18n.t('spree.privacy_policy'),
            I18n.t('spree.returns_policy'),
            I18n.t('spree.shipping_policy')
          )
        end

        it 'is idempotent - does not create duplicates when called multiple times' do
          store.save!

          expect { store.send(:create_default_policies) }.not_to change(Spree::Policy, :count)
          expect(store.policies.count).to eq(4)
        end

        context 'with non-English store locale' do
          let(:store) do
            Spree::Store.new(
              name: 'Other Store 11',
              code: 'other-11',
              url: 'other11.example.com',
              mail_from_address: 'no-reply@example.com',
              default_currency: 'USD',
              supported_currencies: 'USD,EUR,GBP',
              default_locale: 'de'
            )
          end

          before do
            I18n.backend.store_translations(:de, {
              spree: {
                terms_of_service: 'Nutzungsbedingungen',
                privacy_policy: 'Datenschutzrichtlinie',
                returns_policy: 'Rückgaberecht',
                shipping_policy: 'Versandrichtlinie'
              }
            })
          end

          it 'creates policies with translated names in store locale' do
            store.save!

            # Policies are created with the translated name in the base column
            expect(store.policies.pluck(:name)).to contain_exactly(
              'Nutzungsbedingungen',
              'Datenschutzrichtlinie',
              'Rückgaberecht',
              'Versandrichtlinie'
            )
          end
        end
      end

      describe '#ensure_default_channel' do
        let(:store) do
          Spree::Store.new(
            name: 'Other Store 12',
            code: 'other-12',
            url: 'other12.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP'
          )
        end

        it 'creates an "online" channel on save' do
          expect { store.save! }.to change(Spree::Channel, :count).by(1)

          channel = store.default_channel
          expect(channel.code).to eq('online')
          expect(channel.name).to eq('Online Store')
          expect(channel).to be_active
        end

        it 'is idempotent' do
          store.save!
          expect { store.send(:ensure_default_channel) }.not_to change(Spree::Channel, :count)
        end
      end

      describe 'default records', :events do
        it 'are created without publishing events' do
          published = []
          allow(Spree::Events).to receive(:publish).and_wrap_original do |original, name, *rest|
            published << name
            original.call(name, *rest)
          end

          store = spree_stores(:other)

          expect(store.policies).to be_present
          expect(store.default_channel).to be_present
          expect(store.default_delivery_profile).to be_present
          expect(store.default_market).to be_present
          expect(published).to be_empty
        end
      end

      describe '#default_channel' do
        let(:store) { spree_stores(:other) }

        it 'returns the seeded online channel' do
          expect(store.default_channel.code).to eq('online')
        end

        it 'follows the default flag, not the code, when another channel is promoted' do
          pos = Spree::Channel.create!(store: store, name: 'POS', code: 'pos', default: true)
          expect(store.default_channel).to eq(pos)
          expect(store.channels.find_by(code: 'online')).not_to be_default
        end

        it 'still resolves the default channel after the online channel is renamed' do
          store.channels.find_by(code: 'online').update!(code: 'web')
          expect(store.default_channel.code).to eq('web')
        end

        it 'falls back to the first active channel when no channel is flagged default' do
          store.channels.update_all(default: false)
          expect(store.default_channel).to eq(store.channels.active.first)
        end
      end
    end

    describe '#ensure_default_market' do
      context 'when default_country_code is set with shipping coverage' do
        let(:country) { Spree::Country.by_iso('US') }
        let(:store) do
          Spree::Store.new(
            name: 'Other Store 13',
            code: 'other-13',
            url: 'other13.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP'
          )
        end

        before do
          zone = Spree::DeliveryZone.create!(name: 'Delivery Zone 1')
          zone.members.create!(member_type: 'country', country_code: country.iso)
          Spree::DeliveryMethod.create!(
            name: 'UPS Ground 1',
            calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
            delivery_zone: zone
          )
          store.default_country_code = country.iso
        end

        it 'creates a default market named after the country' do
          expect { store.save! }.to change(Spree::Market, :count).by(1)

          market = store.markets.first
          expect(market.name).to eq(country.name)
          expect(market).to be_default
          expect(market.countries).to include(country)
        end

        it 'does not create a second market on re-run' do
          store.save!
          expect { store.send(:ensure_default_market) }.not_to change(Spree::Market, :count)
        end
      end

      context 'when default_country_code is not set' do
        let(:store) do
          Spree::Store.new(
            name: 'Other Store 14',
            code: 'other-14',
            url: 'other14.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP'
          )
        end

        it 'creates a fallback default market so the store always owns one' do
          expect { store.save! }.to change(Spree::Market, :count).by(1)
          expect(store.default_market.currency).to eq('USD')
        end
      end
    end

  end

  describe '#setup_url' do
    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 15',
        code: 'other-15',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        url: 'shop.example.com'
      )
    end

    it 'points at the configured dashboard origin' do
      allow(Spree::Stores::DashboardUrl).to receive(:call).and_return('https://admin.example.com')

      expect(store.setup_url).to eq("https://admin.example.com/setup?token=#{store.setup_token}")
    end

    it 'is nil once the token is spent' do
      store.update!(setup_token: nil)

      expect(store.setup_url).to be_nil
    end
  end

  context 'Validations' do
    describe '#customer_support_email' do
      it 'is valid when blank' do
        store = Spree::Store.new(
          name: 'Other Store 16',
          code: 'other-16',
          url: 'other16.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          customer_support_email: ''
        )
        expect(store).to be_valid
      end

      it 'is valid with a properly formatted email' do
        store = Spree::Store.new(
          name: 'Other Store 17',
          code: 'other-17',
          url: 'other17.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          customer_support_email: 'support@example.com'
        )
        expect(store).to be_valid
      end

      it 'is invalid with a malformed email' do
        store = Spree::Store.new(
          name: 'Other Store 18',
          code: 'other-18',
          url: 'other18.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          customer_support_email: 'not-an-email'
        )
        expect(store).not_to be_valid
        expect(store.errors[:customer_support_email]).to be_present
      end
    end

    describe 'social accounts' do
      it 'accepts a handle or a web address' do
        store = Spree::Store.new(
          name: 'Other Store 19',
          code: 'other-19',
          url: 'other19.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          facebook: 'https://facebook.com/shop',
          twitter: '@shop',
          instagram: 'instagram.com/shop.beans'
        )
        expect(store).to be_valid
      end

      it 'accepts a dotted or non-Latin handle, a port and a protocol-relative address' do
        store = Spree::Store.new(
          name: 'Other Store 20',
          code: 'other-20',
          url: 'other20.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          facebook: '//facebook.com:443/shop',
          twitter: 'café',
          instagram: 'shop.beans'
        )
        expect(store).to be_valid
      end

      it 'refuses a path that climbs out of the account, or a handle with no letter or digit' do
        store = Spree::Store.new(
          name: 'Other Store 21',
          code: 'other-21',
          url: 'other21.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          facebook: '@shop/../../x',
          twitter: '..',
          instagram: '-'
        )
        expect(store).not_to be_valid
        expect(store.errors.attribute_names).to include(:facebook, :twitter, :instagram)
      end

      it 'refuses a scheme hidden behind a tab or a control character' do
        store = Spree::Store.new(
          name: 'Other Store 22',
          code: 'other-22',
          url: 'other22.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          facebook: "java\tscript:alert(1)",
          twitter: "\u0001javascript:alert(1)"
        )
        expect(store).not_to be_valid
        expect(store.errors.attribute_names).to include(:facebook, :twitter)
      end

      it 'refuses a Unicode space or an invisible character' do
        store = Spree::Store.new(
          name: 'Other Store 23',
          code: 'other-23',
          url: 'other23.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          facebook: "https://facebook.com/a\u00A0b",
          twitter: "x.com/\u202Eshop",
          instagram: "instagram.com/a\u2028b"
        )
        expect(store).not_to be_valid
        expect(store.errors.attribute_names).to include(:facebook, :twitter, :instagram)
      end

      it 'keeps a value saved before the format rule from blocking other changes' do
        store = spree_stores(:other)
        store.update_column(:facebook, 'facebook.com/My Shop')
        expect(store.reload.update(name: 'Renamed')).to be(true)
      end

      it 'refuses a web address with a malformed port or with credentials before the host' do
        store = Spree::Store.new(
          name: 'Other Store 24',
          code: 'other-24',
          url: 'other24.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          facebook: 'https://facebook.com:7z/shop',
          twitter: 'https://x.com@evil.example/shop',
          instagram: 'https://'
        )
        expect(store).not_to be_valid
        expect(store.errors.attribute_names).to include(:facebook, :twitter, :instagram)
      end

      it 'refuses a value with any other scheme' do
        store = Spree::Store.new(
          name: 'Other Store 25',
          code: 'other-25',
          url: 'other25.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          facebook: 'javascript:alert(1)',
          twitter: 'javascript:0/alert(1)',
          instagram: 'mailto:a@b.co'
        )
        expect(store).not_to be_valid
        expect(store.errors.attribute_names).to include(:facebook, :twitter, :instagram)
      end

      it 'strips whitespace and stores blank as nil' do
        store = Spree::Store.new(
          name: 'Other Store 26',
          code: 'other-26',
          url: 'other26.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          twitter: '  @shop ',
          instagram: '   '
        )
        expect(store.twitter).to eq('@shop')
        expect(store.instagram).to be_nil
      end
    end
  end

  context 'Translations' do
    let!(:store) do
      Spree::Store.create!(
        code: 'other-27',
        url: 'other27.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        name: 'Store EN'
      )
    end

    before do
      ::Mobility.with_locale(:pl) do
        store.update!(
          name: 'Store PL',
          description: 'PL description'
        )
      end
    end

    let(:store_pl_translation) { store.translations.find_by(locale: 'pl') }

    it 'translates store fields' do
      expect(store.name).to eq('Store EN')

      expect(store_pl_translation).to be_present
      expect(store_pl_translation.name).to eq('Store PL')
    end
  end

  # Saving through the settings page, a translation in another language, or
  # the logo alone each commit an update on the store row, so each publishes
  # once. The payload is covered in spree_api, where the serializer lives.
  describe 'store.updated', :events do
    let!(:store) { spree_stores(:other).tap { |store| store.default_market.update!(supported_locales: 'en,de') } }
    let(:logo) do
      ActiveStorage::Blob.create_and_upload!(
        io: File.open(Spree::Core::Engine.root.join('spec', 'fixtures', 'thinking-cat.jpg')),
        filename: 'logo.jpg',
        content_type: 'image/jpeg'
      )
    end
    let(:published) { [] }

    before do
      allow(Spree::Events).to receive(:publish).and_wrap_original do |original, name, *rest|
        published << name if name.start_with?('store.')
        original.call(name, *rest)
      end
    end

    it 'is published once when a setting changes' do
      store.update!(facebook: 'mystore')

      expect(published).to eq(['store.updated'])
    end

    it 'is published once when only a translation in another language changes' do
      store.reload.upsert_translations('de' => { 'name' => 'Laden', 'seo_title' => 'Laden SEO' })

      expect(published).to eq(['store.updated'])
    end

    it 'is published once when the logo is attached' do
      store.update!(logo_signed_id: logo.signed_id)

      expect(published).to eq(['store.updated'])
    end

    it 'is published once when the logo is removed' do
      store.update!(logo_signed_id: logo.signed_id)
      published.clear

      store.reload.update!(logo_signed_id: nil)

      expect(published).to eq(['store.updated'])
    end

    it 'is attributed to the store that changed, whichever store the caller is in' do
      events = []
      allow(Spree::Events).to receive(:publish).and_wrap_original do |original, *args|
        original.call(*args).tap { |event| events << event }
      end
      other_store = Spree::Store.create!(
        name: 'Other Store 28',
        code: 'other-28',
        url: 'other28.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )

      Spree::Current.with_store(other_store) { store.update!(facebook: 'mystore') }

      expect(events.map(&:store_id)).to eq([store.id])
    end

    it 'is not published when a related record only touches the store' do
      store.touch

      expect(published).to be_empty
    end
  end

  describe 'seller digital asset content types' do
    let(:store) do
      Spree::Store.new(
        name: 'Other Store 29',
        code: 'other-29',
        url: 'other29.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )
    end

    it 'accepts a list of media types' do
      store.preferred_seller_digital_asset_content_types = %w[application/pdf audio/mpeg image/svg+xml]

      expect(store).to be_valid
    end

    # A bare "pdf" would refuse every seller upload with a message about the
    # file, so it is caught where the operator types it.
    it 'refuses an entry that is not a type/subtype' do
      store.preferred_seller_digital_asset_content_types = %w[application/pdf pdf]

      expect(store).not_to be_valid
      expect(store.errors[:preferred_seller_digital_asset_content_types].first).to include('pdf')
    end
  end

  describe 'seller option additions preference' do
    # Anything but the three levels would be read as letting sellers add.
    it 'refuses a value that is not a level' do
      store = Spree::Store.new(
        name: 'Other Store 30',
        code: 'other-30',
        url: 'other30.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        preferred_seller_option_additions: 'all'
      )

      expect(store).not_to be_valid
      expect(store.errors[:preferred_seller_option_additions]).to be_present
    end

    it 'accepts each level' do
      Spree::OptionType::SELLER_ADDITION_LEVELS.each do |level|
        expect(Spree::Store.new(
                 name: "Other Store #{SecureRandom.hex(3)}",
                 code: "other-#{SecureRandom.hex(3)}",
                 url: "other#{SecureRandom.hex(3)}.example.com",
                 mail_from_address: 'no-reply@example.com',
                 default_currency: 'USD',
                 supported_currencies: 'USD,EUR,GBP',
                 preferred_seller_option_additions: level
               )).to be_valid
      end
    end
  end

  describe 'order routing strategy preference' do
    it 'rejects an unregistered strategy' do
      store = Spree::Store.new(
        name: 'Other Store 32',
        code: 'other-32',
        url: 'other32.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        preferred_order_routing_strategy: 'Spree::OrderRouting::Strategy::Reducer'
      )
      expect(store).not_to be_valid
      expect(store.errors[:preferred_order_routing_strategy]).to be_present
    end
  end

  describe 'customer emails taken over by integrations' do
    let(:store) { spree_stores(:other) }
    let(:template_key) { 'spree/order_mailer/confirm_email' }
    let(:replacing_class) do
      Class.new(Spree::Integration) do
        def self.name = 'TestIntegrations::EmailSender'

        preference :replaced, :array, of: :string, default: []

        def replaced_customer_emails = preferred_replaced
      end
    end

    before do
      stub_const('TestIntegrations::EmailSender', replacing_class)
      allow(Spree).to receive(:integrations).and_return(['TestIntegrations::EmailSender'])
    end

    def create_sender(replaced:, active: true, store: self.store)
      TestIntegrations::EmailSender.create!(store: store, active: active, preferred_replaced: replaced)
    end

    describe '#sends_customer_email?' do
      it 'sends by default' do
        expect(store.sends_customer_email?(template_key)).to be(true)
      end

      it 'does not send with customer emails turned off' do
        store.update!(preferred_send_consumer_transactional_emails: false)

        expect(store.sends_customer_email?(template_key)).to be(false)
      end

      it 'does not send an email an active integration takes over' do
        create_sender(replaced: [template_key])

        expect(store.sends_customer_email?(template_key)).to be(false)
      end

      it 'sends while that integration is inactive' do
        create_sender(replaced: [template_key], active: false)

        expect(store.sends_customer_email?(template_key)).to be(true)
      end

      it 'sends an email the integration does not take over' do
        create_sender(replaced: ['spree/order_mailer/cancel_email'])

        expect(store.sends_customer_email?(template_key)).to be(true)
      end

      it "ignores another store's integration" do
        create_sender(replaced: [template_key], store: Spree::Store.create!(
          name: 'Other Store 33',
          code: 'other-33',
          url: 'other33.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP'
        ))

        expect(store.sends_customer_email?(template_key)).to be(true)
      end

      it 'sends past a row whose integration gem was uninstalled' do
        create_sender(replaced: []).update_column(:type, 'Uninstalled::Integration')

        expect(store.sends_customer_email?(template_key)).to be(true)
      end
    end

    describe '#active_integrations' do
      it "reads the current store's request cache without a query" do
        integration = create_sender(replaced: [])
        Spree::Current.store = store
        Spree::Current.integrations = [integration]

        queries = 0
        counter = ->(*, payload) { queries += 1 unless payload[:name].to_s.in?(%w[SCHEMA TRANSACTION]) }

        ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
          expect(store.active_integrations).to eq([integration])
        end

        expect(queries).to eq(0)
      end

      it "loads another store's active integrations" do
        integration = create_sender(replaced: [])
        create_sender(replaced: [], active: false, store: Spree::Store.create!(
          name: 'Other Store 34',
          code: 'other-34',
          url: 'other34.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP'
        ))
        Spree::Current.store = Spree::Store.create!(
          name: 'Other Store 35',
          code: 'other-35',
          url: 'other35.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP'
        )

        expect(store.active_integrations).to eq([integration])
      end
    end
  end

  describe '.current' do
    let!(:store_1) { Spree::Store.first || spree_stores(:other) }

    it 'returns Spree::Current.store' do
      Spree::Current.store = store_1
      expect(subject.class.current).to eql(store_1)
    end

    it 'ignores url argument' do
      Spree::Current.store = store_1
      expect(subject.class.current('other-url.com')).to eql(store_1)
    end
  end

  describe '.default' do
    context 'when a default store is already present' do
      let!(:store_2) do
        Spree::Store.create!(
          name: 'Other Store 36',
          code: 'other-36',
          url: 'other36.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default: true
        )
      end

      before { Spree::Store.where.not(id: store_2.id).update_all(default: false) }

      it 'returns the already existing default store' do
        expect(described_class.default).to eq(store_2)
      end
    end

    context 'when a default store is not present' do
      before do
        described_class::Translation.delete_all
        described_class.delete_all
      end

      it 'returns nil' do
        expect(described_class.default).to be_nil
      end
    end
  end

  describe '.available_locales' do
    let!(:store) do
      Spree::Store.create!(
        name: 'Other Store 37',
        code: 'other-37',
        url: 'other37.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        default: true,
        default_locale: 'en',
        supported_locales: 'en,fr'
      )
    end

    before do
      Spree::Store.where.not(id: store.id).update_all(default: false)
    end

    it 'returns the default store supported locales' do
      expect(described_class.available_locales).to contain_exactly('en', 'fr')
    end
  end

  describe '#countries_available_for_checkout' do
    subject { spree_stores(:other) }

    context 'with markets' do
      let!(:germany) { Spree::Country.by_iso('DE') }
      let!(:france) { Spree::Country.by_iso('FR') }

      before do
        Spree::Market.create!(
          name: 'Market 1',
          default_locale: 'en',
          store: subject,
          countries: [germany],
          currency: 'EUR',
          default: true
        )
        Spree::Market.create!(name: 'Market 2', default_locale: 'en', store: subject, countries: [france], currency: 'EUR')
      end

      it 'returns countries from all markets' do
        countries = subject.countries_available_for_checkout
        expect(countries.map(&:iso)).to contain_exactly('DE', 'FR', 'US')
      end
    end

    context 'without markets' do
      before { allow(subject).to receive(:has_markets?).and_return(false) }

      it 'returns list of all countries' do
        checkout_available_countries_ids = subject.countries_available_for_checkout.map(&:iso)
        all_countries_ids                = Spree::Country.all.map(&:iso)

        expect(checkout_available_countries_ids).to eq(all_countries_ids)
      end
    end
  end

  describe '#states_available_for_checkout' do
    subject { spree_stores(:other) }

    it 'returns list of states associated to country' do
      state_codes = subject.states_available_for_checkout(Spree::Country.by_iso('US')).map(&:abbr)

      expect(state_codes).to include('NY', 'CA')
      expect(state_codes).not_to include('ON')
    end
  end

  describe '#default_country' do
    context 'with markets' do
      let!(:store) { spree_stores(:other) }
      let!(:germany) { Spree::Country.by_iso('DE') }
      let!(:france) { Spree::Country.by_iso('FR') }

      before do
        Spree::Market.create!(
          name: 'Market 3',
          default_locale: 'en',
          store: store,
          countries: [germany, france],
          currency: 'EUR',
          default: true
        )
      end

      it 'derives from the default market' do
        expect(store.default_country).to eq(france) # France comes before Germany alphabetically
      end
    end

    context 'without markets' do
      let!(:country) { Spree::Country.by_iso('US') }
      let(:store) do
        Spree::Store.new(
          name: 'Other Store 38',
          code: 'other-38',
          url: 'other38.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP'
        )
      end

      before { store.write_attribute(:default_country_code, country.iso) }

      it 'returns the store column value' do
        expect(store.default_country).to eq(country)
      end
    end
  end

  describe '#default_country_code=' do
    let(:store) do
      Spree::Store.new(
        name: 'Other Store 39',
        code: 'other-39',
        url: 'other39.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )
    end

    it 'names the country the store defaults to' do
      store.default_country_code = 'GB'

      expect(store.default_country_code).to eq('GB')
      expect(store.default_country.iso).to eq('GB')
    end

    it 'ignores a code no country has' do
      store.default_country_code = 'ZZ'

      expect(store.default_country).to be_nil
    end
  end

  describe '#supported_currencies_list' do
    context 'with markets' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 40',
          code: 'other-40',
          url: 'other40.example.com',
          mail_from_address: 'no-reply@example.com',
          supported_currencies: 'USD,EUR,GBP',
          default_currency: 'USD'
        )
      end

      before do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('FR')],
          name: 'Market 4',
          default_locale: 'en',
          store: store,
          currency: 'USD',
          default: true
        )
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('DE')],
          name: 'Market 5',
          default_locale: 'en',
          store: store,
          currency: 'EUR'
        )
      end

      it 'derives currencies from markets plus the legacy column' do
        # The store's column ('USD,EUR,GBP') stays honored alongside markets.
        expect(store.supported_currencies_list).to contain_exactly(
          ::Money::Currency.find('USD'), ::Money::Currency.find('EUR'), ::Money::Currency.find('GBP')
        )
      end

      it 'puts default currency first' do
        expect(store.supported_currencies_list.first.iso_code).to eq('USD')
      end
    end

    context 'without markets (legacy)' do
      context 'with supported currencies set' do
        let(:currencies) { 'USD, EUR, dummy' }
        let!(:store) do
          Spree::Store.new(
            name: 'Other Store 41',
            code: 'other-41',
            url: 'other41.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: currencies
          )
        end

        it 'returns supported currencies list' do
          expect(store.supported_currencies_list).to contain_exactly(
            ::Money::Currency.find('EUR'), ::Money::Currency.find('USD')
          )
        end
      end

      context 'without supported currencies set' do
        let!(:store) do
          Spree::Store.new(
            name: 'Other Store 42',
            code: 'other-42',
            url: 'other42.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'EUR',
            supported_currencies: nil
          )
        end

        it 'returns default currency only' do
          expect(store.supported_currencies_list).to contain_exactly(
            ::Money::Currency.find('EUR')
          )
        end
      end
    end
  end

  describe '#default_currency' do
    context 'with markets' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 43',
          code: 'other-43',
          url: 'other43.example.com',
          mail_from_address: 'no-reply@example.com',
          supported_currencies: 'USD,EUR,GBP',
          default_currency: 'USD'
        )
      end

      before do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('IT')],
          name: 'Market 6',
          default_locale: 'en',
          store: store,
          currency: 'EUR',
          default: true
        )
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('ES')],
          name: 'Market 7',
          default_locale: 'en',
          store: store,
          currency: 'GBP'
        )
      end

      it 'delegates to default market' do
        expect(store.default_currency).to eq('EUR')
      end
    end

    context 'with markets but no default_currency on store column' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 44',
          code: 'other-44',
          url: 'other44.example.com',
          mail_from_address: 'no-reply@example.com',
          supported_currencies: 'USD,EUR,GBP',
          default_currency: 'USD'
        )
      end

      before do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('NL')],
          name: 'Market 8',
          default_locale: 'en',
          store: store,
          currency: 'GBP',
          default: true
        )
        store.update_column(:default_currency, nil)
      end

      it 'returns default market currency' do
        expect(store.default_currency).to eq('GBP')
      end
    end

    context 'without markets' do
      let(:store) do
        Spree::Store.new(
          name: 'Other Store 45',
          code: 'other-45',
          url: 'other45.example.com',
          mail_from_address: 'no-reply@example.com',
          supported_currencies: 'USD,EUR,GBP',
          default_currency: 'USD'
        )
      end

      it 'returns the store column value' do
        expect(store.default_currency).to eq('USD')
      end
    end

    context 'without markets and no default_currency on store column' do
      let(:store) do
        Spree::Store.new(
          name: 'Other Store 46',
          code: 'other-46',
          url: 'other46.example.com',
          mail_from_address: 'no-reply@example.com',
          supported_currencies: 'USD,EUR,GBP',
          default_currency: nil
        )
      end

      it 'returns nil' do
        expect(store.default_currency).to be_nil
      end
    end
  end

  describe 'the legacy locale and currency columns' do
    let!(:store) do
      Spree::Store.create!(
        name: 'Other Store 47',
        code: 'other-47',
        url: 'other47.example.com',
        mail_from_address: 'no-reply@example.com',
        supported_currencies: 'USD,EUR,GBP',
        default_currency: 'USD',
        default_locale: 'en'
      )
    end
    let(:market) { store.default_market }

    before do
      # The market moved on through Settings → Markets; the store columns kept
      # their values from setup.
      market.update!(currency: 'EUR', default_locale: 'nl', supported_locales: 'en,nl')
    end

    it 'leaves the market alone when another setting is saved' do
      expect { Spree::Store.find(store.id).update!(customer_support_email: 'help@example.com') }.
        not_to(change { market.reload.attributes.slice('currency', 'default_locale', 'supported_locales') })
    end

    it 'leaves the market alone when the columns themselves are written' do
      expect { store.update!(default_currency: 'GBP', default_locale: 'de') }.
        not_to(change { market.reload.attributes.slice('currency', 'default_locale') })
    end

    it 'keeps answering from the default market' do
      store.update!(default_currency: 'GBP', default_locale: 'de')
      reloaded = Spree::Store.find(store.id)

      expect(reloaded.default_currency).to eq('EUR')
      expect(reloaded.default_locale).to eq('nl')
    end
  end

  describe '#default_locale' do
    context 'with markets' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 48',
          code: 'other-48',
          url: 'other48.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default_locale: 'en'
        )
      end

      before do
        Spree::Market.create!(
          countries: [Spree::Country.by_iso('SE')],
          name: 'Market 9',
          currency: 'USD',
          store: store,
          default_locale: 'de',
          default: true
        )
        Spree::Market.create!(name: 'France', currency: 'USD', store: store, countries: [Spree::Country.by_iso('FR')], default_locale: 'fr')
      end

      it 'delegates to default market' do
        expect(store.default_locale).to eq('de')
      end
    end

    context 'with markets but no default_locale on store column' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 49',
          code: 'other-49',
          url: 'other49.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default_locale: nil
        )
      end

      before do
        Spree::Market.create!(name: 'France', currency: 'USD', store: store, countries: [Spree::Country.by_iso('FR')], default_locale: 'fr',
                              default: true)
      end

      it 'returns default market locale' do
        expect(store.default_locale).to eq('fr')
      end
    end

    context 'without markets' do
      let(:store) do
        Spree::Store.new(
          name: 'Other Store 50',
          code: 'other-50',
          url: 'other50.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default_locale: 'en'
        )
      end

      it 'returns the store column value' do
        expect(store.default_locale).to eq('en')
      end
    end

    context 'without markets and no default_locale on store column' do
      let(:store) do
        Spree::Store.new(
          name: 'Other Store 51',
          code: 'other-51',
          url: 'other51.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default_locale: nil
        )
      end

      it 'returns nil' do
        expect(store.default_locale).to be_nil
      end
    end
  end

  describe 'locale validation' do
    it 'accepts listed locales' do
      expect(Spree::Store.new(
               name: 'Other Store 52',
               code: 'other-52',
               url: 'other52.example.com',
               mail_from_address: 'no-reply@example.com',
               default_currency: 'USD',
               supported_currencies: 'USD,EUR,GBP',
               default_locale: 'en-US',
               supported_locales: 'pt-BR,de'
             )).to be_valid
    end

    it 'rejects locales that are not listed' do
      store = Spree::Store.new(
        name: 'Other Store 53',
        code: 'other-53',
        url: 'other53.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        default_locale: 'english',
        supported_locales: 'fr,xx'
      )

      expect(store).not_to be_valid
      expect(store.errors.attribute_names).to include(:default_locale, :supported_locales)
    end
  end

  describe '#supported_locales_list' do
    context 'with markets' do
      let!(:store) do
        Spree::Store.create!(
          name: 'Other Store 54',
          code: 'other-54',
          url: 'other54.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default_locale: 'en'
        )
      end

      before do
        Spree::Market.create!(name: 'Canada', currency: 'USD', store: store, countries: [Spree::Country.by_iso('CA')], default_locale: 'en',
                              supported_locales: 'fr', default: true)
        Spree::Market.create!(name: 'Germany', currency: 'USD', store: store, countries: [Spree::Country.by_iso('DE')], default_locale: 'de',
                              supported_locales: nil)
      end

      it 'includes default_locale from each market even when not in supported_locales' do
        expect(store.supported_locales_list).to contain_exactly('de', 'en', 'fr')
      end

      it 'reads the markets again after a reload' do
        store.supported_locales_list
        store.default_market.update!(supported_locales: %w[fr es])

        expect(store.reload.supported_locales_list).to contain_exactly('de', 'en', 'es', 'fr')
      end
    end

    context 'without markets (legacy)' do
      context 'with supported locales set' do
        let(:store) do
          Spree::Store.new(
            name: 'Other Store 55',
            code: 'other-55',
            url: 'other55.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP',
            default_locale: 'fr',
            supported_locales: 'fr,de'
          )
        end

        it 'returns supported locales list' do
          expect(store.supported_locales_list).to contain_exactly('de', 'fr')
        end
      end

      context 'without supported locales set' do
        let(:store) do
          Spree::Store.new(
            name: 'Other Store 56',
            code: 'other-56',
            url: 'other56.example.com',
            mail_from_address: 'no-reply@example.com',
            default_currency: 'USD',
            supported_currencies: 'USD,EUR,GBP',
            default_locale: nil,
            supported_locales: nil
          )
        end

        it 'returns empty array' do
          expect(store.supported_locales_list).to be_empty
        end
      end
    end
  end

  describe '#default_market' do
    let!(:store) { spree_stores(:other) }

    context 'with a default market' do
      let!(:market) { Spree::Market.create!(name: 'Canada', currency: 'USD', store: store, countries: [Spree::Country.by_iso('CA')], default_locale: 'en', default: true) }
      let!(:other_market) { Spree::Market.create!(name: 'Germany', currency: 'USD', store: store, countries: [Spree::Country.by_iso('DE')], default_locale: 'de') }

      it 'returns the default market' do
        expect(store.default_market).to eq(market)
      end
    end

    context 'without an explicit default' do
      it 'returns the auto-created bootstrap market' do
        expect(store.default_market).to be_present
        expect(store.default_market.default).to be(true)
      end
    end
  end

  describe '#market_for_country' do
    let!(:store) { spree_stores(:other) }
    let!(:country) { Spree::Country.by_iso('DE') }
    let!(:market) do
      Spree::Market.create!(
        name: 'Market 10',
        currency: 'USD',
        default_locale: 'en',
        store: store,
        countries: [country]
      )
    end

    it 'returns the market containing the country' do
      expect(store.market_for_country(country)).to eq(market)
    end

    it 'returns nil for a country not in any market' do
      other_country = Spree::Country.by_iso('IT')
      expect(store.market_for_country(other_country)).to be_nil
    end
  end

  describe '#countries_from_markets' do
    let!(:store) { spree_stores(:other) }
    let!(:country_a) { Spree::Country.by_iso('DE') }
    let!(:country_b) { Spree::Country.by_iso('FR') }
    let!(:country_c) { Spree::Country.by_iso('PL') }

    context 'with markets' do
      before do
        Spree::Market.create!(
          name: 'Market 11',
          default_locale: 'en',
          default: true,
          store: store,
          countries: [country_a, country_b],
          currency: 'USD'
        )
        Spree::Market.create!(name: 'Market 12', default_locale: 'en', store: store, countries: [country_c], currency: 'EUR')
      end

      it 'returns countries from all markets' do
        countries = store.countries_from_markets
        expect(countries.map(&:iso)).to contain_exactly(country_a.iso, country_b.iso, country_c.iso, 'US')
      end

      it 'orders by name' do
        names = store.countries_from_markets.map(&:name)
        expect(names).to eq(names.sort)
      end

      it 'does not include countries not in any market' do
        other_country = Spree::Country.by_iso('IT')
        expect(store.countries_from_markets.map(&:iso)).not_to include(other_country.iso)
      end
    end

    context 'without markets' do
      it 'returns the bootstrap market country' do
        expect(store.countries_from_markets.map(&:iso)).to eq(['US'])
      end
    end
  end

  describe '#default_stock_location' do
    # A persisted store must be the current one: stock locations are
    # store-scoped and resolve their store from Spree::Current.
    subject { spree_stores(:other) }

    before { Spree::Current.store = subject }

    context 'with default stock location' do
      let!(:default_stock_location) do
        Spree::StockLocation.create!(
          name: 'Location 1',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: subject,
          default: true
        )
      end

      it 'returns the default stock location' do
        expect(subject.default_stock_location).to eq(default_stock_location)
      end

      # The lookup is scoped to this store's own locations on both counts —
      # another store's default is not this one's, and neither is a seller's.
      it 'ignores a default belonging to another store' do
        Spree::StockLocation.create!(
          name: 'Location 57',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          store: Spree::Store.create!(name: 'Other Store 57', code: 'other-57', url: 'other57.example.com',
                                      mail_from_address: 'no-reply@example.com', default_currency: 'USD', supported_currencies: 'USD,EUR,GBP'),
          default: true
        )

        expect(subject.default_stock_location).to eq(default_stock_location)
      end

      it 'ignores a seller default' do
        seller = Spree::Seller.create!(name: 'Seller 1', store: subject)
        seller.stock_locations.create!(store: subject, name: 'Seller warehouse', default: true)

        expect(subject.default_stock_location).to eq(default_stock_location.reload)
      end
    end

    context 'without default stock location' do
      it 'creates a new default stock location' do
        expect { subject.default_stock_location }.to change(Spree::StockLocation, :count).by(1)
        expect(subject.default_stock_location.default?).to eq(true)
        expect(subject.default_stock_location.country).to eq(subject.default_country)
        expect(subject.default_stock_location.name).to eq(I18n.t('spree.default_stock_location_name'))
      end
    end
  end

  describe '#countries_with_shipping_coverage' do
    let(:store) { spree_stores(:other) }

    # One worldwide delivery method covers every country.
    before { Spree::DeliveryMethod.delete_all }

    context 'with country-type zones with shipping methods' do
      let(:country1) { Spree::Country.by_iso('DE') }
      let(:country2) { Spree::Country.by_iso('FR') }
      let!(:zone) { Spree::DeliveryZone.create!(name: 'Delivery Zone 2') }

      before do
        zone.members.create!(member_type: 'country', country_code: country1.iso)
        zone.members.create!(member_type: 'country', country_code: country2.iso)
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 2',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          delivery_zone: zone
        )
      end

      it 'returns countries from those zones' do
        result = store.countries_with_shipping_coverage
        expect(result).to include(country1, country2)
      end
    end

    context 'with state-type zones with shipping methods' do
      let(:country) { Spree::Country.by_iso('CA') }
      let(:state) { country.states.first }
      let!(:zone) { Spree::DeliveryZone.create!(name: 'Delivery Zone 3') }

      before do
        zone.members.create!(member_type: 'state', country_code: state.country_code, state_code: state.abbr)
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 3',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          delivery_zone: zone
        )
      end

      it 'returns countries inferred from state-type zones' do
        result = store.countries_with_shipping_coverage
        expect(result).to include(country)
      end
    end

    context 'when zone has no shipping method' do
      let(:country) { Spree::Country.by_iso('DE') }
      let!(:zone) { Spree::DeliveryZone.create!(name: 'Delivery Zone 4') }

      before do
        zone.members.create!(member_type: 'country', country_code: country.iso)
      end

      it 'does not include countries from that zone' do
        expect(store.countries_with_shipping_coverage).not_to include(country)
      end
    end

    context 'when no shipping zones exist' do
      before { Spree::Zone.delete_all }

      it 'returns empty relation' do
        expect(store.countries_with_shipping_coverage).to be_empty
      end
    end

    context 'when country appears in multiple zones' do
      let(:country) { Spree::Country.by_iso('DE') }
      let!(:zone1) { Spree::DeliveryZone.create!(name: 'Delivery Zone 5') }
      let!(:zone2) { Spree::DeliveryZone.create!(name: 'Delivery Zone 6') }

      before do
        zone1.members.create!(member_type: 'country', country_code: country.iso)
        zone2.members.create!(member_type: 'country', country_code: country.iso)
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 4',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          delivery_zone: zone1
        )
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 5',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          delivery_zone: zone2
        )
      end

      it 'deduplicates countries' do
        result = store.countries_with_shipping_coverage
        expect(result.count { |candidate| candidate.iso == country.iso }).to eq(1)
      end
    end
  end

  describe '#formatted_url' do
    let(:store) do
      Spree::Store.new(
        name: 'Other Store 58',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        code: 'mystore',
        url: 'mystore.mydomain.dev'
      )
    end

    it { expect(store.formatted_url).to eq('http://mystore.mydomain.dev:3000') }

    context 'url with port' do
      let(:store) do
        Spree::Store.new(
          name: 'Other Store 59',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          code: 'mystore',
          url: 'localhost:3000'
        )
      end

      it { expect(store.formatted_url).to eq('http://localhost:3000') }
    end

    context 'on production' do
      before { allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new('production')) }

      it { expect(store.formatted_url).to eq('https://mystore.mydomain.dev') }
    end
  end

  describe '#allowed_origin?' do
    let(:store) { spree_stores(:other) }

    before do
      Spree::AllowedOrigin.create!(store: store, origin: 'https://myshop.com')
      Spree::AllowedOrigin.create!(store: store, origin: 'http://localhost')
    end

    # Matching rules (scheme/host/port, loopback exemption, edge cases) are unit-tested
    # on Spree::AllowedOrigin#matches?. These cover the store-level aggregation over
    # multiple allowed origins and the public method's guards.
    it 'matches when any allowed origin matches' do
      expect(store.allowed_origin?('https://myshop.com/reset-password')).to be true
      expect(store.allowed_origin?('http://localhost:3000/reset-password')).to be true
    end

    it 'does not match when no allowed origin matches' do
      expect(store.allowed_origin?('https://evil.com/page')).to be false
      expect(store.allowed_origin?('https://myshop.com:8080/checkout')).to be false
    end

    it 'returns false for blank or invalid url' do
      expect(store.allowed_origin?(nil)).to be false
      expect(store.allowed_origin?('')).to be false
      expect(store.allowed_origin?('not a url')).to be false
    end
  end

  describe '#storefront_url' do
    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 60',
        code: 'other-60',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        url: 'backend.example.com'
      )
    end

    context 'when the storefront_url preference is set' do
      before do
        store.update!(preferred_storefront_url: 'https://preferred.example.com')
        Spree::AllowedOrigin.create!(store: store, origin: 'https://shop.example.com', created_at: 1.day.ago)
      end

      it 'returns the preference over allowed origins' do
        expect(store.storefront_url).to eq('https://preferred.example.com')
      end
    end

    context 'when allowed origins exist' do
      before do
        Spree::AllowedOrigin.create!(store: store, origin: 'https://shop.example.com', created_at: 1.day.ago)
      end

      it 'returns the first allowed origin' do
        expect(store.storefront_url).to eq('https://shop.example.com')
      end

      it 'returns the oldest allowed origin when multiple exist' do
        Spree::AllowedOrigin.create!(store: store, origin: 'https://staging.example.com', created_at: Time.current)

        expect(store.storefront_url).to eq('https://shop.example.com')
      end

      it 'skips loopback origins even when they are oldest' do
        Spree::AllowedOrigin.create!(store: store, origin: 'http://localhost:3001', created_at: 1.week.ago)

        expect(store.storefront_url).to eq('https://shop.example.com')
      end
    end

    context 'when only loopback origins exist' do
      before do
        Spree::AllowedOrigin.create!(store: store, origin: 'http://localhost:3001')
      end

      it 'falls back to formatted_url' do
        expect(store.storefront_url).to eq(store.formatted_url)
      end
    end

    context 'when no allowed origins exist' do
      it 'falls back to formatted_url' do
        expect(store.storefront_url).to eq(store.formatted_url)
      end
    end
  end

  describe 'preferred_storefront_url normalization' do
    let(:store) { spree_stores(:other) }

    it 'normalizes free-form input to a canonical origin' do
      store.update!(preferred_storefront_url: 'MyShop.example.com/checkout?x=1')

      expect(store.preferred_storefront_url).to eq('https://myshop.example.com')
    end

    it 'rejects unparseable input' do
      store.preferred_storefront_url = 'not a url'

      expect(store).not_to be_valid
      expect(store.errors[:preferred_storefront_url]).to be_present
    end
  end

  describe 'preferred_timezone' do
    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 61',
        url: 'other61.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        code: "regional-#{SecureRandom.hex(4)}"
      )
    end

    it 'converts a Rails time zone name to its IANA name' do
      store.update!(preferred_timezone: 'Eastern Time (US & Canada)')

      expect(store.preferred_timezone).to eq('America/New_York')
    end

    it 'keeps an IANA name and UTC as given' do
      store.update!(preferred_timezone: 'Europe/Berlin')
      expect(store.preferred_timezone).to eq('Europe/Berlin')

      store.update!(preferred_timezone: 'UTC')
      expect(store.preferred_timezone).to eq('UTC')
    end

    it 'rejects a value that names no time zone' do
      store.preferred_timezone = 'Mars/Olympus_Mons'

      expect(store).not_to be_valid
      expect(store.errors[:preferred_timezone]).to be_present
    end

    it 'does not block saving other settings while a Rails name awaits the upgrade step' do
      store.update_columns(preferences: store.preferences.merge(timezone: 'Eastern Time (US & Canada)'))
      store.reload

      expect(store.update(preferred_guest_checkout: false)).to be(true)
    end

    it 'blocks saving while a stored value no upgrade can convert stays in place' do
      store.update_columns(preferences: store.preferences.merge(timezone: 'Mars/Olympus_Mons'))
      store.reload

      expect(store.update(preferred_guest_checkout: false)).to be(false)
      expect(store.errors[:preferred_timezone]).to be_present
    end
  end

  describe 'preferred_admin_locale' do
    let(:store) do
      Spree::Store.create!(
        name: 'Other Store 62',
        url: 'other62.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        code: "regional-#{SecureRandom.hex(4)}"
      )
    end

    it 'stores the listed spelling of a locale code and clears a blank one' do
      store.update!(preferred_admin_locale: 'pt_br')
      expect(store.preferred_admin_locale).to eq('pt-BR')

      store.update!(preferred_admin_locale: '')
      expect(store.preferred_admin_locale).to be_blank
    end

    it 'rejects a locale Spree does not list' do
      store.preferred_admin_locale = 'klingon'

      expect(store).not_to be_valid
      expect(store.errors[:preferred_admin_locale]).to be_present
    end

    it 'does not block saving other settings while a stored spelling awaits the upgrade step' do
      store.update_columns(preferences: store.preferences.merge(admin_locale: 'en_US'))
      store.reload

      expect(store.update(preferred_guest_checkout: false)).to be(true)
    end
  end

  describe 'units' do
    let(:store) do
      Spree::Store.new(
        name: 'Other Store 63',
        code: 'other-63',
        url: 'other63.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP'
      )
    end

    it 'rejects a unit system or weight unit outside its list' do
      store.preferred_unit_system = 'nautical'
      store.preferred_weight_unit = 'stone'

      expect(store).not_to be_valid
      expect(store.errors[:preferred_unit_system]).to be_present
      expect(store.errors[:preferred_weight_unit]).to be_present
    end

    it 'accepts a store saved with no unit before the check existed' do
      store.preferred_unit_system = nil
      store.preferred_weight_unit = ''

      expect(store).to be_valid
    end
  end

  describe 'capture method' do
    let(:store) { spree_stores(:other) }

    it 'charges at checkout unless told otherwise' do
      expect(store.resolved_capture_method).to eq('checkout')
      expect(store).to be_capture_at_checkout
    end

    it 'answers the matching question for each value' do
      store.preferred_capture_method = 'on_dispatch'
      expect(store).to be_capture_on_dispatch
      expect(store).not_to be_capture_at_checkout

      store.preferred_capture_method = 'manual'
      expect(store).to be_capture_manually
    end

    it 'rejects a value outside the vocabulary' do
      store.preferred_capture_method = 'whenever'

      expect(store).not_to be_valid
      expect(store.errors[:preferred_capture_method]).to be_present
    end

    describe 'deprecated accessors' do
      before { allow(Spree::Deprecation).to receive(:warn) }

      it 'reads the old names off the new preference' do
        store.preferred_capture_method = 'on_dispatch'

        expect(store.preferred_auto_capture).to be false
        expect(store.preferred_auto_capture_on_dispatch).to be true
      end

      it 'writes charging at checkout through the old name' do
        store.preferred_capture_method = 'manual'
        store.preferred_auto_capture = true

        expect(store.preferred_capture_method).to eq('checkout')
      end

      it 'writes charging on dispatch through the old name' do
        store.preferred_auto_capture_on_dispatch = true

        expect(store.preferred_capture_method).to eq('on_dispatch')
      end

      # Turning the old flag off says only "not at checkout", so a store
      # already charging on dispatch must keep doing that.
      it 'keeps an existing dispatch choice when the old flag is turned off' do
        store.preferred_capture_method = 'on_dispatch'
        store.preferred_auto_capture = false

        expect(store.preferred_capture_method).to eq('on_dispatch')
      end

      it 'falls back to charging manually when the old flag is turned off at checkout' do
        store.preferred_capture_method = 'checkout'
        store.preferred_auto_capture = false

        expect(store.preferred_capture_method).to eq('manual')
      end
    end
  end

  describe 'storefront setup task' do
    let(:store) { spree_stores(:other) }

    describe '#storefront_setup?' do
      subject { store.storefront_setup? }

      context 'with a saved storefront URL' do
        before do
          store.update!(preferred_storefront_url: 'https://shop.example.com')
        end

        it { is_expected.to be true }

        it 'marks the setup task as done' do
          expect(store.setup_task_done?(:setup_storefront)).to be true
        end
      end

      context 'without a saved storefront URL' do
        before do
          Spree::AllowedOrigin.create!(store: store, origin: 'https://shop.example.com')
        end

        it 'stays pending even when an allowed origin exists' do
          expect(subject).to be false
        end
      end
    end

    it 'drops the memoized checklist on reload' do
      expect(store.setup_tasks.find { |t| t.name == 'setup_storefront' }.done).to be false

      store.update!(preferred_storefront_url: 'https://shop.example.com')

      expect(store.reload.setup_tasks.find { |t| t.name == 'setup_storefront' }.done).to be true
    end
  end

  describe 'address setup task' do
    let(:store) { spree_stores(:other) }

    def create_london_warehouse(**attributes)
      Spree::StockLocation.create!(
        name: 'London',
        store: store,
        default: true,
        address1: '1 Warehouse Way',
        city: 'London',
        zipcode: 'SW1A 1AA',
        country_code: 'GB',
        **attributes
      )
    end

    describe '#address_setup?' do
      subject { store.address_setup? }

      context 'with no stock location' do
        it { is_expected.to be_falsey }
      end

      context 'with a stock location carrying no address' do
        before do
          Spree::StockLocation.create!(
            name: 'Location 3',
            country_code: 'US',
            state_code: 'NY',
            active: true,
            backorderable_default: true,
            propagate_all_variants: false,
            store: store,
            address1: nil,
            city: nil
          )
        end

        it 'stays pending' do
          expect(subject).to be_falsey
          expect(store.setup_task_done?(:setup_address)).to be false
        end
      end

      context 'with a postable address on the default location' do
        before do
          create_london_warehouse
        end

        it 'marks the setup task as done' do
          expect(subject).to be true
          expect(store.setup_task_done?(:setup_address)).to be true
        end
      end

      # The checklist must ask about the location returns actually route to,
      # or a merchant fills in one address and their parcels go to another.
      context 'when a returns-enabled location has no address' do
        before do
          create_london_warehouse(returns_enabled: false)
          Spree::StockLocation.create!(name: 'Returns desk', store: store, country_code: 'US', returns_enabled: true)
        end

        it 'reads the location that accepts returns' do
          expect(subject).to be_falsey
        end
      end

      # Every flag off still leaves an address to collect: it is what carriers
      # rate against, not only where returns land.
      context 'when no location accepts returns' do
        before do
          create_london_warehouse(returns_enabled: false)
        end

        it { is_expected.to be true }
      end

      context 'when the addressed location is inactive' do
        before do
          create_london_warehouse(active: false)
        end

        it { is_expected.to be_falsey }
      end

      # The operator's checklist asks for the operator's address. A seller's
      # warehouse is on the same table and would otherwise answer for it.
      context 'when only a seller owns an addressed location' do
        before do
          seller = Spree::Seller.create!(name: 'Seller 2', store: store)
          create_london_warehouse(seller: seller, address1: '1 Seller Way')
        end

        it { is_expected.to be_falsey }
      end
    end

    # `default_stock_location` creates the row when it is missing, and this
    # checklist is evaluated on every dashboard render.
    it 'does not provision a stock location just by being asked' do
      expect { store.address_setup? }.not_to change(Spree::StockLocation, :count)
    end
  end

  describe '#payment_method_setup?' do
    let(:store) { spree_stores(:other) }

    subject { store.payment_method_setup? }

    context 'with no payment methods' do
      it { is_expected.to be false }
    end

    context 'with only a store credit payment method' do
      before { Spree::PaymentMethod::StoreCredit.create!(name: 'Store Credit 1', auto_capture: true, store: store) }

      it { is_expected.to be false }
    end

    context 'when the only non-store-credit methods are admin-only' do
      before do
        Spree::Gateway::Bogus.create!(name: 'Credit Card 1', store: store, storefront_visible: false)
        Spree::PaymentMethod::Check.create!(name: 'Check 1', store: store, storefront_visible: false)
      end

      it 'stays pending' do
        expect(subject).to be false
        expect(store.setup_task_done?(:setup_payment_method)).to be false
      end
    end

    context 'with an active storefront-visible payment method' do
      before { Spree::Gateway::Bogus.create!(name: 'Credit Card 2', store: store) }

      it 'marks the setup task as done' do
        expect(subject).to be true
        expect(store.setup_task_done?(:setup_payment_method)).to be true
      end
    end

    context 'when the storefront-visible method is inactive' do
      before { Spree::Gateway::Bogus.create!(name: 'Credit Card 3', store: store, active: false) }

      it { is_expected.to be false }
    end
  end
  describe '#abandoned_cart_cutoff' do
    let(:store) do
      Spree::Store.new(
        name: 'Other Store 64',
        code: 'other-64',
        url: 'other64.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        preferred_abandoned_cart_after_hours: 6
      )
    end

    it "measures the store's window back from the time given, or from now" do
      time = Time.utc(2026, 12, 1, 12, 0)

      expect(store.abandoned_cart_cutoff(time)).to eq(Time.utc(2026, 12, 1, 6, 0))
      freeze_time { expect(store.abandoned_cart_cutoff).to eq(6.hours.ago) }
    end
  end

  describe '#payout_provider_instance' do
    let(:payouts_store) { spree_stores(:other) }

    it 'answers with the store’s own provider' do
      expect(payouts_store.payout_provider_instance).to be_a(Spree::PayoutProvider::System)
    end

    it 'stores the class name of a provider named by its shorthand' do
      payouts_store.preferred_payout_provider = 'system'

      expect(payouts_store.preferred_payout_provider).to eq('Spree::PayoutProvider::System')
      expect(payouts_store).to be_valid
    end

    # A store object held across a settings change must not keep paying
    # through whoever was configured before.
    it 'follows the setting when it changes' do
      other = Class.new(Spree::PayoutProvider::Base) do
        def self.name = 'TestOtherPayoutProvider'
      end
      stub_const('TestOtherPayoutProvider', other)
      allow(Spree).to receive(:payout_providers).and_return([Spree::PayoutProvider::System, other])

      payouts_store.payout_provider_instance
      payouts_store.preferred_payout_provider = 'TestOtherPayoutProvider'

      expect(payouts_store.payout_provider_instance).to be_a(other)
    end
  end
end
