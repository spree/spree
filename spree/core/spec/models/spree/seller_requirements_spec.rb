require 'spec_helper'

RSpec.describe 'seller requirement kinds', type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:newcomer) }

  describe Spree::SellerRequirements::AcceptTerms do
    let(:requirement) { Spree::SellerRequirements::AcceptTerms.create!(store: store) }
    let(:terms_policy) do
      store.policies.with_matching_name(I18n.t('spree.terms_of_service')).first ||
        store.policies.create!(name: I18n.t('spree.terms_of_service'))
    end

    it 'is unmet until the seller accepts' do
      expect(requirement.satisfied?(seller)).to be false
    end

    # The seller panel renders this as "Read the terms" beside the accept
    # button — accepting something they cannot read is not consent.
    it 'points at the terms when the marketplace configured a link' do
      requirement.update!(preferred_terms_url: 'https://example.com/terms')

      expect(requirement.action_url(seller)).to eq('https://example.com/terms')
    end

    it 'has no link when none is configured' do
      expect(requirement.action_url(seller)).to be_nil
    end

    # The panel renders the link as an href, so only an address a browser
    # opens as a page is accepted.
    it 'refuses a link that is not an http(s) address' do
      requirement.preferred_terms_url = 'javascript:alert(1)'

      expect(requirement).not_to be_valid
      expect(requirement.errors[:preferred_terms_url]).to be_present
    end

    it 'does not hand out a stored link that is not an http(s) address' do
      requirement.preferred_terms_url = 'javascript:alert(1)'
      requirement.save!(validate: false)

      expect(requirement.reload.action_url(seller)).to be_nil
    end

    it 'trims a pasted link' do
      requirement.update!(preferred_terms_url: ' https://example.com/terms ')

      expect(requirement.reload.preferred_terms_url).to eq('https://example.com/terms')
    end

    # A link stored before the check existed must not block other changes.
    it 'still saves another change when the stored link is not an http(s) address' do
      requirement.preferred_terms_url = 'www.example.com/terms'
      requirement.save!(validate: false)

      expect(requirement.reload.update(position: 2)).to be(true)
      expect(requirement.update(preferred_terms_body: '<p>Rewritten.</p>')).to be(true)
    end

    it 'leaves a stored link as it is when another change is saved' do
      requirement.preferred_terms_url = ' www.example.com/terms '
      requirement.save!(validate: false)

      expect(requirement.reload.update(position: 2)).to be(true)
      expect(requirement.reload.preferred_terms_url).to eq(' www.example.com/terms ')
    end

    # Accepting something they cannot read is not consent — the panel
    # renders this markup in the checklist.
    it 'exposes the terms the marketplace wrote on the requirement' do
      requirement.update!(preferred_terms_body: '<p>Be excellent to each other.</p>')

      expect(requirement.terms_html).to include('Be excellent to each other')
    end

    it 'falls back to the store Terms of Service when none were written here' do
      terms_policy.update!(body: '<p>Shop fairly.</p>')

      expect(requirement.terms_html).to include('Shop fairly')
    end

    it 'prefers the requirement body over the store policy' do
      terms_policy.update!(body: '<p>Shop fairly.</p>')
      requirement.update!(preferred_terms_body: '<p>Seller agreement.</p>')

      expect(requirement.terms_html).to include('Seller agreement')
      expect(requirement.terms_html).not_to include('Shop fairly')
    end

    it 'strips markup a seller must not be served' do
      requirement.update!(preferred_terms_body: '<p>Fine</p><script>alert(1)</script>')

      expect(requirement.terms_html).to include('Fine')
      expect(requirement.terms_html).not_to include('<script>')
    end

    it 'has no terms when neither the requirement nor the store wrote any' do
      expect(requirement.terms_html).to be_nil
    end

    it 'is met once they have' do
      seller.update!(terms_accepted_at: Time.current)

      expect(requirement.satisfied?(seller)).to be true
    end

    it 'asks again when the terms were rewritten after the seller accepted' do
      seller.update!(terms_accepted_at: 1.year.ago)
      requirement.update!(preferred_terms_effective_from: 1.month.ago.iso8601)

      expect(requirement.satisfied?(seller)).to be false
    end

    # A cut-off that is not a fixed instant would move on its own: parse turns
    # "09:00" into nine o'clock today, so a seller compliant yesterday would
    # fall out overnight.
    it 'refuses a time with no date, which would move every midnight' do
      requirement.preferred_terms_effective_from = '09:00'

      expect(requirement).not_to be_valid
      expect(requirement.errors.full_messages.join).to match(/not a date/i)
    end

    it 'refuses a relative date' do
      requirement.preferred_terms_effective_from = 'tomorrow'

      expect(requirement).not_to be_valid
    end

    # The operator types a date meaning midnight where they trade. Reading it
    # in the server's zone would move the deadline by hours for every store
    # that is not on it.
    it 'reads the date in the store’s timezone, not the server’s' do
      stub_store_preferences(store, timezone: 'Asia/Tokyo')
      requirement.update!(preferred_terms_effective_from: '2026-01-01')

      expect(requirement.effective_from).to eq(Time.find_zone('Asia/Tokyo').iso8601('2026-01-01'))
      expect(requirement.effective_from.utc).to eq(Time.utc(2025, 12, 31, 15, 0, 0))
    end

    it 'falls back when the store carries a timezone nothing recognizes' do
      stub_store_preferences(store, timezone: 'Not/AZone')
      requirement.update!(preferred_terms_effective_from: '2026-01-01')

      expect(requirement.effective_from).to be_present
    end

    it 'takes a date and a full timestamp' do
      requirement.preferred_terms_effective_from = '2026-01-01'
      expect(requirement).to be_valid

      requirement.preferred_terms_effective_from = '2026-01-01T09:00:00Z'
      expect(requirement).to be_valid
    end

    it 'stays met for a seller who accepted the current terms' do
      requirement.update!(preferred_terms_effective_from: 1.month.ago.iso8601)
      seller.update!(terms_accepted_at: 1.day.ago)

      expect(requirement.satisfied?(seller)).to be true
    end
  end

  describe Spree::SellerRequirements::CompleteProfile do
    let(:requirement) { Spree::SellerRequirements::CompleteProfile.create!(store: store) }

    it 'asks for the fields the operator ticked' do
      requirement.update!(preferred_require_about: true, preferred_require_logo: false)

      expect(requirement.satisfied?(seller)).to be false

      seller.update!(about: 'We sell things.')

      expect(requirement.satisfied?(seller)).to be true
    end

    # The contact email is how the marketplace reaches the seller, not part of
    # the public profile, so it is only asked for when the operator opts in.
    it 'does not ask for a contact email by default' do
      seller.update!(about: 'We sell things.', contact_email: nil)
      seller.logo.attach(io: StringIO.new('logo'), filename: 'logo.png', content_type: 'image/png')

      expect(requirement.satisfied?(seller)).to be true
    end

    it 'ignores the fields they did not' do
      requirement.update!(preferred_require_about: false, preferred_require_logo: false,
                          preferred_require_cover_photo: false, preferred_require_contact_email: false)

      expect(requirement.satisfied?(seller)).to be true
    end

    # A ticked field the seller has not filled is otherwise invisible: the
    # checklist line only says "complete your profile".
    it 'names what is still missing, and nothing once it is complete' do
      requirement.update!(preferred_require_about: true, preferred_require_logo: false,
                          preferred_require_contact_email: true)
      seller.update!(about: nil, contact_email: nil)

      expect(requirement.blocker(seller)).to eq(
        state: 'incomplete', message: 'Still missing: a description and a contact email.'
      )

      seller.update!(about: 'We sell things.')

      # The email is edited on a different page than the rest of the profile,
      # so the panel needs to know when it is the only gap left.
      expect(requirement.blocker(seller)[:state]).to eq('contact_email_missing')

      seller.update!(contact_email: 'hello@example.com')

      expect(requirement.blocker(seller)).to be_nil
    end
  end

  describe Spree::SellerRequirements::BillingAddress do
    let(:requirement) { Spree::SellerRequirements::BillingAddress.create!(store: store) }

    it 'is met once an address is saved' do
      expect(requirement.satisfied?(seller)).to be false

      seller.update!(billing_address: Spree::Address.new(
        company: 'Acme Industrial', address1: '1 Lovely Street', city: 'New York', postal_code: '10118',
        phone: '555-555-0199', country_code: 'US', state_code: 'NY', owner: seller
      ))

      expect(requirement.satisfied?(seller.reload)).to be true
    end
  end

  describe Spree::SellerRequirements::Policy do
    let(:requirement) { Spree::SellerRequirements::Policy.create!(name: 'Returns Policy', store: store) }

    it 'is met once the seller publishes the document it names' do
      expect(requirement.satisfied?(seller)).to be false

      Spree::Policy.create!(owner: seller, name: 'Returns Policy', body: '<p>Send it back.</p>')

      expect(requirement.satisfied?(seller.reload)).to be true
    end

    it 'does not count a policy with nothing written in it' do
      Spree::Policy.create!(owner: seller, name: 'Returns Policy', body: '')

      expect(requirement.satisfied?(seller.reload)).to be false
    end

    it 'matches the name regardless of case or surrounding space' do
      Spree::Policy.create!(owner: seller, name: '  returns policy ', body: '<p>Send it back.</p>')

      expect(requirement.satisfied?(seller.reload)).to be true
    end

    it 'ignores a policy that is not the one it asks for' do
      Spree::Policy.create!(owner: seller, name: 'Shipping Policy', body: '<p>Two days.</p>')

      expect(requirement.satisfied?(seller.reload)).to be false
    end

    it 'ignores another seller’s policies' do
      other_seller = spree_sellers(:other_newcomer)
      Spree::Policy.create!(owner: other_seller, name: 'Returns Policy', body: '<p>Send it back.</p>')

      expect(requirement.satisfied?(seller.reload)).to be false
    end

    # One row per document, so a marketplace asking for two tracks them apart
    # and a seller who has written one sees that line go green.
    it 'tracks each requested document separately' do
      shipping = Spree::SellerRequirements::Policy.create!(store: store, name: 'Shipping Policy')
      Spree::Policy.create!(owner: seller, name: 'Returns Policy', body: '<p>Send it back.</p>')
      seller.reload

      expect(requirement.satisfied?(seller)).to be true
      expect(shipping.satisfied?(seller)).to be false
    end

    it 'may be added more than once' do
      expect(described_class.allow_multiple?).to be true
      expect { Spree::SellerRequirements::Policy.create!(store: store, name: 'Shipping Policy') }.not_to raise_error
    end
  end

  describe Spree::SellerRequirements::MinimumProducts do
    let(:requirement) { Spree::SellerRequirements::MinimumProducts.create!(store: store) }

    it 'counts the seller’s own listings' do
      expect(requirement.satisfied?(seller)).to be false

      spree_products(:shirt).tap { |product| product.update!(seller: seller) }

      expect(requirement.satisfied?(seller.reload)).to be true
    end

    it 'asks for as many as the operator configured' do
      requirement.update!(preferred_minimum_count: 2)
      spree_products(:shirt).tap { |product| product.update!(seller: seller) }

      expect(requirement.satisfied?(seller.reload)).to be false
    end

    it 'asks for nothing when configured to zero' do
      requirement.update!(preferred_minimum_count: 0)

      expect(requirement.satisfied?(seller)).to be true
    end
  end

  describe Spree::SellerRequirements::DeliveryMethod do
    let(:requirement) { Spree::SellerRequirements::DeliveryMethod.create!(store: store) }

    it 'is unmet while nothing can ship the seller’s goods' do
      expect(requirement.satisfied?(seller)).to be false
    end

    it 'is met by a method the seller made themselves' do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 1',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store,
        seller: seller
      )

      expect(requirement.satisfied?(seller.reload)).to be true
    end

    it 'is met by a marketplace method the operator shares with sellers' do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 2',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store,
        available_to_sellers: true
      )

      expect(requirement.satisfied?(seller.reload)).to be true
    end

    it 'is not met by a marketplace method the operator keeps to themselves' do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 3',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store
      )

      expect(requirement.satisfied?(seller.reload)).to be false
    end

    it 'is not met by a method a customer never sees' do
      Spree::DeliveryMethod.create!(
        name: 'UPS Ground 4',
        calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
        store: store,
        seller: seller,
        storefront_visible: false
      )

      expect(requirement.satisfied?(seller.reload)).to be false
    end
  end

  # Measurements, not merely a row: a default box with blank sides quotes the
  # goods alone (docs/plans/6.0-seller-package-types.md).
  describe Spree::SellerRequirements::PackageType do
    let(:requirement) { Spree::SellerRequirements::PackageType.create!(store: store) }

    # Marked default, with every measurement the parcel quote needs.
    def measured_box(**attributes)
      Spree::PackageType.create!(
        store: store, name: 'Box', kind: 'box', default: true, length: 30, width: 20, height: 15, weight: 0.4,
        dimensions_unit: 'cm', weight_unit: 'kg', **attributes
      )
    end

    it 'is unmet while the seller has recorded no box' do
      expect(requirement.satisfied?(seller)).to be false
    end

    it 'is met by a fully measured default box of the seller’s own' do
      measured_box(seller: seller)

      expect(requirement.satisfied?(seller.reload)).to be true
    end

    it 'is not met by a box the seller has not marked default' do
      measured_box(seller: seller, default: false)

      expect(requirement.satisfied?(seller.reload)).to be false
    end

    # A seller quoting through the marketplace's shared rates still packs and
    # posts their own parcel, so the operator's box does not answer for them.
    it 'is not met by the marketplace’s own box' do
      measured_box

      expect(requirement.satisfied?(seller.reload)).to be false
    end

    it 'is not met by another seller’s box' do
      measured_box(seller: spree_sellers(:other_newcomer))

      expect(requirement.satisfied?(seller.reload)).to be false
    end

    %i[length width height weight].each do |measurement|
      it "is not met while #{measurement} is blank" do
        measured_box(seller: seller, measurement => nil)

        expect(requirement.satisfied?(seller.reload)).to be false
      end

      it "is not met while #{measurement} is zero" do
        measured_box(seller: seller, measurement => 0)

        expect(requirement.satisfied?(seller.reload)).to be false
      end
    end
  end

  describe Spree::SellerRequirements::RequiredCustomFields do
    let(:requirement) { Spree::SellerRequirements::RequiredCustomFields.create!(store: store) }

    it 'asks nothing while the operator has named no fields' do
      expect(requirement.satisfied?(seller)).to be true
    end

    it 'is unmet until the chosen field has a value' do
      definition = Spree::CustomFieldDefinition.create!(
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Seller',
        namespace: 'compliance',
        key: 'vat_number'
      )
      requirement.update!(custom_field_definitions: [definition])

      expect(requirement.satisfied?(seller)).to be false

      seller.custom_fields.create!(custom_field_definition: definition, value: 'PL1234567890')

      expect(requirement.satisfied?(seller.reload)).to be true
    end

    it 'refuses a field defined for something other than a seller' do
      product_field = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_2',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Product'
      )

      link = requirement.seller_requirement_custom_fields.new(custom_field_definition: product_field)

      expect(link).not_to be_valid
      expect(link.errors[:custom_field_definition].join).to match(/defined for sellers/i)
    end

    it 'refuses a field owned by another store' do
      foreign_field = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_3',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        store: spree_stores(:other),
        resource_type: 'Spree::Seller'
      )

      link = requirement.seller_requirement_custom_fields.new(custom_field_definition: foreign_field)

      expect(link).not_to be_valid
      expect(link.errors[:custom_field_definition].join).to match(/same store/i)
    end

    it 'forgets a field the operator deleted rather than asking for it forever' do
      definition = Spree::CustomFieldDefinition.create!(
        namespace: 'custom',
        key: 'custom_field_4',
        label: 'Custom Field',
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        resource_type: 'Spree::Seller'
      )
      requirement.update!(custom_field_definitions: [definition])

      definition.destroy

      expect(requirement.reload.custom_field_definitions).to be_empty
      expect(requirement.satisfied?(seller)).to be true
    end
  end

  describe Spree::SellerRequirements::Document do
    let(:requirement) { Spree::SellerRequirements::Document.create!(name: 'Document 1', store: store) }

    it 'is not met by an accepted submission carrying no file' do
      Spree::SellerRequirementSubmission.create!(
        status: 'accepted',
        reviewed_at: Time.current,
        seller: seller,
        requirement: requirement
      )

      expect(requirement.satisfied?(seller)).to be false
    end

    it 'is met by an accepted submission with a file' do
      Spree::SellerRequirementSubmission.create!(
        status: 'accepted',
        reviewed_at: Time.current,
        seller: seller,
        requirement: requirement,
        file: attachable_fixture('thinking-cat.jpg')
      )

      expect(requirement.satisfied?(seller)).to be true
    end

    it 'is met by a waiver, which is the point of one' do
      Spree::SellerRequirementSubmission.create!(
        status: 'waived',
        reviewed_at: Time.current,
        seller: seller,
        requirement: requirement
      )

      expect(requirement.satisfied?(seller)).to be true
    end
  end
  describe Spree::SellerRequirements::ReturnsAddress do
    let(:requirement) { Spree::SellerRequirements::ReturnsAddress.create!(store: store) }

    # A location with no address on it tells a shopper nothing about where to
    # post the parcel, so having the row is not the same as being ready.
    it 'is unmet while the seller location has no address' do
      seller.stock_locations.create!(store: store, name: 'Warehouse', default: true)

      expect(requirement.satisfied?(seller.reload)).to be false
    end

    it 'is met once the returns location can be posted to' do
      seller.stock_locations.create!(store: store, name: 'Warehouse', default: true,
                                     address1: '1 Seller Way', city: 'London', country_code: 'GB')

      expect(requirement.satisfied?(seller.reload)).to be true
    end

    it 'is unmet when the seller has no location at all' do
      expect(requirement.satisfied?(seller)).to be false
    end
  end

end
