require 'spec_helper'

describe Spree::Address, type: :model do
  use_record_fixtures

  it_behaves_like 'metadata' do
    let(:new_record) do
      Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        city: 'New York',
        postal_code: '10118',
        phone: '555-555-0199',
        country_code: 'US',
        state_code: 'NY'
      )
    end
  end

  describe 'after_commit :async_geocode' do
    let(:address) do
      Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199'
      )
    end

    it 'geocodes the address in the background' do
      expect { address.save! }.
        to have_enqueued_job(Spree::Addresses::GeocodeAddressJob).
        on_queue(Spree.queues.addresses).
        exactly(:once)

      job = Spree::Addresses::GeocodeAddressJob.queue_adapter.enqueued_jobs.last
      expect(job['arguments']).to contain_exactly(address.id)
    end

    context "when geocoding data didn't change" do
      before { address.save! }

      it 'skips geocoding' do
        expect { address.update!(company: 'New Test Company') }.to_not have_enqueued_job(Spree::Addresses::GeocodeAddressJob)
      end
    end
  end

  context 'default values' do
    context 'with a customer owner' do
      let(:user) do
        Spree.customer_class.create!(
          email: 'customer1@example.com',
          password: 'secret123',
          first_name: 'John',
          last_name: 'Snow'
        )
      end
      let(:address) { Spree::Address.new(owner: user) }

      it 'sets owner_id and first/last name from the customer' do
        expect(address.owner_id).to eq(user.id)
        expect(address.first_name).to eq('John')
        expect(address.last_name).to eq('Snow')
      end
    end
  end

  describe 'clone (deprecated, becomes the standard Ruby clone in 6.3)' do
    before { allow(Spree::Deprecation).to receive(:warn) }

    it 'warns and points at #snapshot' do
      spree_addresses(:home).clone

      expect(Spree::Deprecation).to have_received(:warn).with(/#snapshot/)
    end

    it 'creates a copy of the address with the exception of the id, label, owner, updated_at and created_at attributes' do
      state = Spree::State.resolve('US', 'MD')
      original = Spree::Address.create!(
        owner: spree_customers(:jane),
        country_code: Spree::Country.by_iso('US').iso,
        state_code: state.abbr,
        label: 'Home',
        address1: FFaker::Address.street_address,
        address2: FFaker::Address.secondary_address,
        alternative_phone: FFaker::PhoneNumberAU.mobile_phone_number,
        city: FFaker::AddressUS.city,
        first_name: FFaker::Name.first_name,
        last_name: FFaker::Name.last_name,
        company: FFaker::Company.name,
        phone: FFaker::PhoneNumber.short_phone_number,
        state_name: state.name,
        postal_code: Spree::TestingSupport::CountryPool.postal_code_for('US')
      )

      cloned = original.clone

      expect(cloned.address1).to eq(original.address1)
      expect(cloned.address2).to eq(original.address2)
      expect(cloned.alternative_phone).to eq(original.alternative_phone)
      expect(cloned.city).to eq(original.city)
      expect(cloned.country_code).to eq(original.country_code)
      expect(cloned.first_name).to eq(original.first_name)
      expect(cloned.last_name).to eq(original.last_name)
      expect(cloned.company).to eq(original.company)
      expect(cloned.phone).to eq(original.phone)
      expect(cloned.state_abbr).to eq(original.state_abbr)
      expect(cloned.state_name).to eq(original.state_name)
      expect(cloned.postal_code).to eq(original.postal_code)

      expect(cloned.user_id).to be_nil
      expect(cloned.label).to be_nil

      expect(cloned.id).not_to eq(original.id)
      expect(cloned.created_at).not_to eq(original.created_at)
      expect(cloned.updated_at).not_to eq(original.updated_at)
    end
  end

  describe 'delegated method' do
    context 'Country' do
      let(:country) { @default_store.default_country }
      let(:address) { spree_addresses(:home).tap { |home| home.update!(country_code: country.iso) } }

      context '#country_iso3' do
        it 'return proper country_iso_name' do
          expect(address.country_iso3).to eq 'USA'
        end
      end
    end
  end

  context 'validation' do
    # Countries and subdivisions are reference data now, so these are real
    # places rather than invented ones: Maryland is a subdivision of the US,
    # and Poland requires no subdivision at all.
    let(:country) { Spree::Country.by_iso('US') }
    let(:state) { Spree::State.resolve('US', 'MD') }
    let(:stateless_country) { Spree::Country.by_iso('PL') }
    let(:address) do
      Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        address1: '3 Lovely Street',
        city: 'New York',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        country_code: country.iso,
        state_code: nil
      )
    end

    it 'state_name is not nil and country does not have any states' do
      address.country_code = stateless_country.iso
      address.postal_code = Spree::TestingSupport::CountryPool.postal_code_for('PL')
      address.state_code = nil
      address.state_name = 'Somewhere'
      expect(address).to be_valid
    end

    it 'errors when state_name is nil' do
      address.state_name = nil
      address.state_code = nil
      expect(address).not_to be_valid
    end

    # Erasure truncates a postcode to the part that establishes where a sale
    # was taxed, so a stored value can be shorter than its country's format.
    # The formatter indexes backwards to place the separator and raises on a
    # short one — saving such a row has to fail validation, not blow up.
    it 'refuses a postcode too short for its country without raising' do
      short = Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        address1: '4 Lovely Street',
        city: 'New York',
        company: 'Company',
        phone: '555-555-0199',
        country_code: 'GB',
        state_code: nil,
        state_name: 'London',
        postal_code: 'NW'
      )

      expect { short.valid? }.not_to raise_error
      expect(short).not_to be_valid
    end

    it 'full state name is in state_name and country does contain that state' do
      address.state_name = 'Maryland'
      expect(address).to be_valid
      expect(address.state).not_to be_nil
      expect(address.state_name).to be_nil
    end

    it 'state abbr is in state_name and country does contain that state' do
      address.state_name = state.abbr
      expect(address).to be_valid
      expect(address.state_abbr).to eq('MD')
      expect(address.state_name).to be_nil
    end

    it 'state is entered but country does not contain that state' do
      address.state_code = state.abbr
      address.country_code = 'CA'
      address.postal_code = Spree::TestingSupport::CountryPool.postal_code_for('CA')
      address.valid?
      # The Maryland code means nothing in Canada, so it is dropped and the
      # address is left with no subdivision at all.
      expect(address.errors['state']).to eq(["can't be blank"])
    end

    it 'both state and state_name are entered but country does not contain the state' do
      address.state_code = state.abbr
      address.state_name = 'maryland'
      address.country_code = stateless_country.iso
      address.postal_code = Spree::TestingSupport::CountryPool.postal_code_for('PL')
      expect(address).to be_valid
      expect(address.state_abbr).to be_nil
    end

    it 'lets a state_name sent with a country change replace a code that is valid in both countries' do
      address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '5 Lovely Street',
        city: 'New York',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        country_code: 'US',
        state_code: 'NY'
      )
      address.update!(country_code: 'HU', state_name: 'Budapest', postal_code: '1011')

      expect(address.reload.state_code).to eq('BU')
      expect(address.state_name).to be_nil
    end

    it 'both state and state_name are entered and country does contain the state' do
      address.state_code = state.abbr
      address.state_name = 'maryland'
      expect(address).to be_valid
      expect(address.state_name).to be_nil
    end

    it 'does not require a state when the country does not require one' do
      address.country_code = stateless_country.iso
      address.postal_code = Spree::TestingSupport::CountryPool.postal_code_for(stateless_country.iso)
      address.state_code = nil
      address.state_name = nil
      expect(address).to be_valid
    end

    context 'when phone is required' do
      before { @default_store.update!(preferred_address_requires_phone: true) }

      after { @default_store.update!(preferred_address_requires_phone: false) }

      it 'validates presence of the phone' do
        address.phone = ''
        address.valid?
        expect(address.errors['phone']).to eq(["can't be blank"])
      end
    end

    context 'when company is required' do
      it 'validates presence of the company' do
        stub_store_preferences(company_field_enabled: true, address_requires_company: true)

        address.company = ''
        address.valid?
        expect(address.errors['company']).to eq(["can't be blank"])
      end

      # Requiring a field the customer is never shown would make checkout
      # unfinishable, so the requirement follows the field being on the form.
      it 'stays optional while the company field is hidden' do
      address.state_code = state.abbr
        stub_store_preferences(company_field_enabled: false, address_requires_company: true)

        address.company = ''
        expect(address).to be_valid
      end
    end

    it 'requires postal_code' do
      address.postal_code = ''
      address.valid?
      expect(address.errors['postal_code']).to include("can't be blank")
    end

    it 'requires first_name' do
      address.first_name = ''
      address.valid?
      expect(address.errors['first_name']).to include("can't be blank")
    end

    it 'requires last_name' do
      address.last_name = ''
      address.valid?
      expect(address.errors['last_name']).to include("can't be blank")
    end

    context 'postal code validation' do
      it 'validates the postal code' do
        allow(address.country).to receive(:iso).and_return('US')
        address.postal_code = 'abc'
        address.valid?
        expect(address.errors['postal_code']).to include('is invalid')
      end

      it 'accepts a zip code with surrounding white space' do
        allow(address.country).to receive(:iso).and_return('US')
        address.postal_code = ' 12345 '
        address.valid?
        expect(address.errors['postal_code']).not_to include('is invalid')
      end

      it 'accepts an unformatted zip code' do
        address.country_code = 'GB'
        address.postal_code = '	AL38QE'
        address.valid?
        expect(address.errors['postal_code']).not_to include('is invalid')
      end

      context 'does not validate' do
        it 'is for quick checkout' do
          address.postal_code = 'abc'
          address.quick_checkout = true
          address.valid?
          expect(address.errors['postal_code']).not_to include('is invalid')
        end

        it 'does not have a country' do
          address.country_code = nil
          address.valid?
          expect(address.errors['postal_code']).not_to include('is invalid')
        end

        it 'country does not require a postal code' do
          allow(address.country).to receive(:zipcode_required?).and_return(false)
          address.valid?
          expect(address.errors['postal_code']).not_to include('is invalid')
        end

        it 'does not have an iso' do
          allow(address.country).to receive(:iso).and_return(nil)
          address.valid?
          expect(address.errors['postal_code']).not_to include('is invalid')
        end

        it 'does not have a postal code' do
          address.postal_code = ''
          address.valid?
          expect(address.errors['postal_code']).not_to include('is invalid')
        end

        it 'postal code is nil' do
          address.postal_code = nil
          address.valid?
          expect(address.errors['postal_code']).not_to include('is invalid')
        end

        it 'does not have a supported country iso' do
          allow(address.country).to receive(:iso).and_return('XX')
          address.valid?
          expect(address.errors['postal_code']).not_to include('is invalid')
        end
      end
    end

    context 'postal code not required' do
      before { allow(address).to receive_messages require_postal_code?: false }

      it 'shows no errors when phone is blank' do
        address.postal_code = ''
        address.valid?
        expect(address.errors[:postal_code].size).to eq 0
      end
    end
  end

  describe 'after create' do
    context 'when user is assigned and it has default name' do
      it 'should assign address name to the user' do
        user = Spree.customer_class.create!(
          email: 'customer2@example.com',
          password: 'secret123',
          first_name: nil,
          last_name: nil
        )
        Spree::Address.create!(
          address1: '6 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          owner: user,
          first_name: 'John',
          last_name: 'Doe'
        )

        expect(user.reload.first_name).to eq 'John'
        expect(user.reload.last_name).to eq 'Doe'
      end
    end
  end

  context '#full_name' do
    context 'both first and last names are present' do
      let(:address) do
        Spree::Address.create!(
          address1: '7 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          first_name: 'Michael',
          last_name: 'Jackson'
        )
      end

      specify { expect(address.full_name).to eq('Michael Jackson') }
    end
  end

  context '#state_text' do
    # Virginia is a real US subdivision, so the code is what gets stored.
    let(:virginia) { Spree::State.resolve('US', 'VA') }

    context 'state is blank' do
      # A country that requires no subdivision keeps free text as-is.
      let(:address) do
        Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '8 Lovely Street',
          city: 'New York',
          company: 'Company',
          phone: '555-555-0199',
          country_code: Spree::Country.by_iso('PL').iso,
          state_code: nil,
          postal_code: '00-001',
          state_name: 'Somewhere Else'
        )
      end

      specify { expect(address.state_text).to eq('Somewhere Else') }
    end

    context 'the subdivision is known' do
      let(:address) do
        Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '9 Lovely Street',
          city: 'New York',
          country_code: 'US',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          state_code: virginia.abbr
        )
      end

      specify { expect(address.state_text).to eq('VA') }
    end
  end

  context '#state_name_text' do
    let(:virginia) { Spree::State.resolve('US', 'VA') }

    context 'state_name is blank' do
      let(:address) do
        Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '10 Lovely Street',
          city: 'New York',
          country_code: 'US',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          state_code: virginia.abbr,
          state_name: nil
        )
      end

      specify { expect(address.state_name_text).to eq('Virginia') }
    end

    context 'state is blank' do
      let(:address) do
        Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '11 Lovely Street',
          city: 'New York',
          company: 'Company',
          phone: '555-555-0199',
          country_code: Spree::Country.by_iso('PL').iso,
          state_code: nil,
          postal_code: '00-001',
          state_name: 'Somewhere Else'
        )
      end

      specify { expect(address.state_name_text).to eq('Somewhere Else') }
    end
  end

  context '#clear_state' do
    let(:address) { spree_addresses(:home) }

    before { address.state_name = 'maryland' }

    it { expect { address.send(:clear_state) }.to change(address, :state).to(nil).from(address.state) }
    it { expect { address.send(:clear_state) }.not_to change(address, :state_name) }
  end

  context '#clear_state_name' do
    let(:address) { spree_addresses(:home) }

    before { address.state_name = 'maryland' }

    it { expect { address.send(:clear_state_name) }.not_to change(address, :state_abbr) }
    it { expect { address.send(:clear_state_name) }.to change(address, :state_name).to(nil).from('maryland') }
  end

  context '#clear_invalid_state_entities' do
    # Pinned: the contexts below move
    # the address to Japan to prove a foreign subdivision is dropped, which
    # only holds while the starting country isn't Japan itself.
    let(:country) { Spree::Country.by_iso('US') }
    let(:state) { Spree::State.resolve('US', 'NY') }
    let(:address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '12 Lovely Street',
        city: 'New York',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        country_code: country.iso,
        state_code: state.abbr
      )
    end

    def clear_state_entities
      address.send(:clear_invalid_state_entities)
    end

    context 'state not present and state_name both not present' do
      before do
        address.state_code = nil
        address.state_name = nil
        clear_state_entities
      end

      it { expect(address.state).to be_nil }
      it { expect(address.state_name).to be_nil }
    end

    context 'state_name not present and state present ' do
      before { address.state_name = nil }

      context 'state belongs to a different country than to which address is associated' do
        before do
          # Japan's subdivision codes are numeric, so a US code cannot
          # coincidentally be valid there.
          address.country_code = 'JP'
          address.postal_code = Spree::TestingSupport::CountryPool.postal_code_for('JP')
          clear_state_entities
        end

        it { expect(address.state).to be_nil }
        it { expect(address.state_name).to be_nil }
      end

      context 'state belongs to the same country associated with address' do
        before { clear_state_entities }

        it { expect(address.state).to eq(state) }
        it { expect(address.state_name).to be_nil }
      end
    end

    context 'state not present and state_name present' do
      before do
        address.state_code = nil
        address.state_name = state.name
      end

      context 'when country has no states and state is required' do
        before do
          address.country_code = 'US'
          clear_state_entities
        end

        it { expect(address.state).to be_nil }
        it { expect(address.state_name).to eq(state.name) }
      end

      context 'when country has states' do
        before do
          address.state_name = state.name
          clear_state_entities
        end

        it { expect(address.state).to be_nil }
        it { expect(address.state_name).to eq(state.name) }
      end

      context 'when country has no states and state is not required' do
        before do
          # Hong Kong genuinely has no subdivisions in the ISO data.
          address.country_code = 'HK'
          address.state_name = state.name
          clear_state_entities
        end

        it { expect(address.state).to be_nil }
        # A country with no subdivisions has nothing to match the text
        # against, so it stays as the customer typed it.
        it { expect(address.state_name).to eq(state.name) }
      end
    end
  end

  context '#==' do
    let(:address) { spree_addresses(:home) }
    let(:address2) { address.snapshot }

    context 'same addresses' do
      it { expect(address == address2).to eq(true) }
    end

    context 'different addresses' do
      before { address2.first_name = 'Someone Else' }

      it { expect(address == address2).to eq(false) }
    end
  end

  context 'editable & destroy' do
    subject(:destroy_address) { address.destroy }

    let(:address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '13 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end
    let(:address2) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '14 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end
    let(:address3) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '15 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end

    let(:order) { spree_orders(:placed) }
    let(:user) { spree_customers(:jane) }

    before { order.update_attribute(:bill_address, address2) }

    it 'has required attributes' do
      # Every conditionally-required field, whatever the store's settings —
      # phone and company both default to off.
      expect(Spree::Address.required_fields).to eq([:first_name, :last_name, :address1, :city, :country, :postal_code, :phone, :company])
    end

    it 'is editable' do
      expect(address).to be_editable
    end

    it 'can be deleted' do
      expect(address).to be_can_be_deleted
    end

    it "isn't editable when there is an associated order" do
      expect(address2).to_not be_editable
    end

    it "can't be deleted when there is an associated order" do
      expect(address2).to_not be_can_be_deleted
    end

    it 'can be deleted when there is an incomplete associated order' do
      spree_orders(:empty).tap { |order| order.update!(customer: user, bill_address: address3) }

      expect(address3).to be_can_be_deleted
    end

    it 'is destroyed without saving used' do
      address.destroy
      expect(Spree::Address.where(['id = (?)', address.id])).to be_empty
    end

    context 'when an incomplete order references the address' do
      let!(:incomplete_order) do
        spree_orders(:other_empty).tap do |order|
          order.update!(customer: user, bill_address: address, ship_address: address)
        end
      end

      it 'detaches the address from the order and resets it to the address step' do
        address.destroy

        incomplete_order.reload
        expect(incomplete_order.bill_address_id).to be_nil
        expect(incomplete_order.ship_address_id).to be_nil
        expect(incomplete_order.reload.completed_at).to be_nil
      end

      it 'still hard-deletes the address' do
        address.destroy
        expect(Spree::Address.where(id: address.id)).to be_empty
      end

      it "leaves another user's order referencing the same address untouched" do
        other_order = spree_orders(:third_empty).tap do |order|
          order.update!(customer: spree_customers(:sam), bill_address: address, ship_address: address)
        end

        address.destroy

        expect(other_order.reload.ship_address_id).to eq(address.id)
        expect(other_order.bill_address_id).to eq(address.id)
        expect(other_order.reload.ship_address_id).to eq(address.id)
      end

      context 'when the address is also used by a completed order' do
        let!(:completed_order) do
          spree_orders(:placed).tap { |order| order.update!(bill_address: address, ship_address: address) }
        end

        it 'soft-deletes the address and keeps it associated to all orders' do
          address.destroy

          expect(address.reload.deleted_at).to be_present
          expect(incomplete_order.reload.bill_address_id).to eq(address.id)
          expect(incomplete_order.ship_address_id).to eq(address.id)
          expect(completed_order.reload.bill_address_id).to eq(address.id)
        end
      end
    end

    context 'when saving user raises error' do
      before do
        user.update(ship_address: address2, bill_address: address2)
        user.reload
        allow_any_instance_of(Spree.customer_class).to receive(:save!).and_raise(ActiveRecord::RecordInvalid.new)
      end

      it 'does not set deleted_at attribute for address' do
        expect { address2.destroy }.to raise_error(ActiveRecord::RecordInvalid)
        expect(address2.reload.deleted_at).to be_nil
      end
    end

    describe '#assign_new_default_address_to_user' do
      shared_examples 'default address' do
        context 'when 2 addresses are available' do
          let!(:address2_quick_checkout) do
            Spree::Address.create!(
              first_name: 'John',
              last_name: 'Doe',
              address1: '16 Lovely Street',
              city: 'New York',
              country_code: 'US',
              state_code: 'NY',
              postal_code: '10118',
              company: 'Company',
              phone: '555-555-0199',
              owner: user,
              quick_checkout: true
            )
          end
          let!(:address3) do
            Spree::Address.create!(
              first_name: 'John',
              last_name: 'Doe',
              address1: '17 Lovely Street',
              city: 'New York',
              country_code: 'US',
              state_code: 'NY',
              postal_code: '10118',
              company: 'Company',
              phone: '555-555-0199',
              owner: user
            )
          end

          it 'assigns last available address as default to bill and ship address' do
            user.update!(bill_address: address, ship_address: address)
            destroy_address
            expect(user.bill_address).to eq(address3)
            expect(user.ship_address).to eq(address3)

            address3.destroy

            expect(user.bill_address).to eq(address2)
            expect(user.ship_address).to eq(address2)
          end
        end

        context 'when the only address left is invalid' do
          before do
            address2.update_columns(address1: nil, city: nil, postal_code: nil, phone: nil)
            user.update_columns(bill_address_id: address.id, ship_address_id: address.id)
          end

          it 'does not raise errors and sets addresses to nil' do
            expect { destroy_address }.not_to raise_error
            expect(user.bill_address).to be_nil
            expect(user.ship_address).to be_nil
          end
        end

        context 'when the only address left is soft-deleted' do
          before do
            address2.update_columns(deleted_at: Time.current)
          end

          it 'does not raise errors and sets addresses to nil' do
            expect { destroy_address }.not_to raise_error
            expect(user.bill_address).to be_nil
            expect(user.ship_address).to be_nil
          end
        end

        context 'when deleted address was not assigned to the user' do
          before { address.update(owner: nil) }

          it 'does not touch user' do
            expect{ destroy_address }.not_to change{ user.reload.updated_at }
          end
        end

        context 'when deleted address was not default' do
          before do
            user.update_columns(bill_address_id: address2.id, ship_address_id: address2.id)
            user.reload
          end

          it 'does not change user bill address' do
            expect{ destroy_address }.not_to change{ user.reload.bill_address_id }
          end

          it 'does not change user ship address' do
            expect{ destroy_address }.not_to change{ user.reload.ship_address_id }
          end
        end
      end

      context 'when address is deleted' do
        it 'is deleted' do
          destroy_address
          expect(Spree::Address.find_by(id: address.id)).to be_nil
        end

        it_behaves_like 'default address'
      end

      context 'when address is soft deleted' do
        let!(:order) { spree_orders(:placed).tap { |order| order.update!(bill_address: address, ship_address: address) } }

        it 'is soft deleted' do
          destroy_address
          expect(Spree::Address.find_by(id: address.id).deleted_at).to be_present
        end

        it_behaves_like 'default address'
      end
    end
  end

  describe 'destroying a company address book default' do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 1') }
    let!(:remaining) do
      Spree::Address.create!(
        address1: '18 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        label: 'Site 18',
        owner: company,
        created_at: 2.days.ago
      )
    end
    let!(:address) do
      Spree::Address.create!(
        address1: '19 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        label: 'Site 19',
        owner: company,
        created_at: 1.day.ago
      )
    end

    before { company.update!(default_bill_address: address, default_ship_address: address) }

    it 'hands both defaults to the most recent remaining entry' do
      address.destroy

      company.reload
      expect(company.default_bill_address_id).to eq(remaining.id)
      expect(company.default_ship_address_id).to eq(remaining.id)
    end

    it 'only moves the slots the deleted address held' do
      # Older than `remaining`, so a wrongly moved billing slot would land on
      # `remaining` instead of staying here.
      other = Spree::Address.create!(
        address1: '20 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        label: 'Site 20',
        owner: company,
        created_at: 3.days.ago
      )
      company.update!(default_bill_address: other)

      address.destroy

      company.reload
      expect(company.default_bill_address_id).to eq(other.id)
      expect(company.default_ship_address_id).to eq(remaining.id)
    end

    it 'leaves the defaults alone when the deleted address held neither' do
      company.update!(default_bill_address: remaining, default_ship_address: remaining)

      expect { address.destroy }.not_to(change { company.reload.slice(:default_bill_address_id, :default_ship_address_id) })
    end

    it 'skips a soft-deleted entry when picking the replacement' do
      remaining.update_column(:deleted_at, Time.current)

      address.destroy

      company.reload
      expect(company.default_bill_address_id).to be_nil
      expect(company.default_ship_address_id).to be_nil
    end

    it 'locks the address before its owner' do
      skip 'SQLite has no row locks' if ActiveRecord::Base.connection.adapter_name == 'SQLite'

      locked_tables = []
      record = lambda do |*, payload|
        locked_tables << payload[:sql][/FROM ["`]?(\w+)["`]?/, 1] if payload[:sql].include?('FOR UPDATE')
      end

      ActiveSupport::Notifications.subscribed(record, 'sql.active_record') { address.destroy }

      expect(locked_tables.uniq.first(2)).to eq(%w[spree_addresses spree_companies])
    end

    it 'leaves empty slots alone when an unsaved entry is destroyed' do
      company.update!(default_bill_address: nil, default_ship_address: nil)

      company.addresses.build.destroy

      company.reload
      expect(company.default_bill_address_id).to be_nil
      expect(company.default_ship_address_id).to be_nil
    end

    context 'when it is the last entry' do
      before { remaining.destroy }

      it 'clears both defaults' do
        address.destroy

        company.reload
        expect(company.default_bill_address_id).to be_nil
        expect(company.default_ship_address_id).to be_nil
      end
    end

    context 'when a placed order used the address, so it is only soft-deleted' do
      before do
        order = spree_orders(:placed)
        order.update_column(:bill_address_id, address.id)
      end

      it 'still hands the defaults over' do
        address.destroy

        expect(address.reload.deleted_at).to be_present
        company.reload
        expect(company.default_bill_address_id).to eq(remaining.id)
        expect(company.default_ship_address_id).to eq(remaining.id)
      end
    end

    context 'on a division' do
      let(:company) do
        Spree::Company.create!(
          name: 'Division',
          kind: 'division',
          store: @default_store,
          parent: Spree::Company.create!(name: 'Acme Corp', store: @default_store)
        )
      end

      it "hands the defaults to the division's own remaining entry" do
        Spree::Address.create!(
          address1: '21 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 21',
          owner: company.parent,
          created_at: Time.current
        )

        address.destroy

        company.reload
        expect(company.default_bill_address_id).to eq(remaining.id)
        expect(company.default_ship_address_id).to eq(remaining.id)
      end
    end

    context 'when the company itself is destroyed' do
      it 'destroys its addresses without touching the defaults on the way out' do
        expect_any_instance_of(Spree::Company).not_to receive(:replace_default_address)

        expect { company.destroy! }.to change(Spree::Address, :count).by(-2)
      end
    end
  end

  describe '#normalized_postal_code' do
    it 'strips spaces and dashes and upcases' do
      expect(Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        address1: '22 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        company: 'Company',
        phone: '555-555-0199',
        postal_code: ' sw1a 1-aa '
      ).normalized_postal_code).to eq('SW1A1AA')
      expect(Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        address1: '23 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        company: 'Company',
        phone: '555-555-0199',
        postal_code: nil
      ).normalized_postal_code).to eq('')
    end
  end

  describe '#saved_change_to_destination?' do
    let(:address) { spree_addresses(:home) }

    it 'ignores a change to who receives the parcel' do
      address.update!(phone: '555-0000', first_name: 'Other')
      expect(address.saved_change_to_destination?).to be(false)
    end

    it 'reports a change to where the parcel goes' do
      address.update!(address1: '5 Edited Way')
      expect(address.saved_change_to_destination?).to be(true)
    end
  end

  describe '#company' do
    let(:company) { Spree::Company.create!(name: 'Acme Logistics') }

    it 'is the stored line' do
      expect(Spree::Address.create!(
        address1: '24 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        phone: '555-555-0199',
        label: 'Site 24',
        owner: company,
        company: 'Acme Logistics — Dock B'
      ).company).to eq('Acme Logistics — Dock B')
    end

    it "tracks the owning node's current name when nothing is stored" do
      address = Spree::Address.create!(
        address1: '25 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        phone: '555-555-0199',
        label: 'Site 25',
        owner: company,
        company: nil
      )
      company.update!(name: 'Acme Freight')

      expect(address.reload.company).to eq('Acme Freight')
    end

    it 'is nil when nothing is stored and no company owns the address' do
      expect(Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '26 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        phone: '555-555-0199',
        company: nil
      ).company).to be_nil
    end

    # Stands in for a reader an app layers on the column, such as `encrypts :company, ignore_case: true`.
    it 'reads through the attribute reader rather than the raw column' do
      address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '27 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        phone: '555-555-0199',
        company: 'acme logistics'
      )
      allow_any_instance_of(Spree::Address.send(:generated_attribute_methods)).to receive(:company).and_return('Acme Logistics')

      expect(address.company).to eq('Acme Logistics')
    end

    it 'does not load a customer owner to find no company' do
      address = Spree::Address.find(Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '28 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        phone: '555-555-0199',
        owner: spree_customers(:jane),
        company: nil
      ).id)

      expect(address.company).to be_nil
      expect(address.association(:owner)).not_to be_loaded
    end
  end

  describe '#to_s' do
    let(:address) { spree_addresses(:home) }

    it 'is displayed as string' do
      a = address
      expect(address.to_s).to eq("#{a.full_name}<br/>#{a.company}<br/>#{a.address1}<br/>#{a.address2}<br/>#{a.city}, #{a.state_text} #{a.postal_code}<br/>#{a.country}")
      address.company = nil
      expect(address.to_s).to eq("#{a.full_name}<br/>#{a.address1}<br/>#{a.address2}<br/>#{a.city}, #{a.state_text} #{a.postal_code}<br/>#{a.country}")
    end

    context 'address contains HTML' do
      it 'properly escapes HTML' do
        dangerous_string = '<script>alert("BOOM!")</script>'
        address = Spree::Address.create!(
          last_name: 'Doe',
          address1: '29 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          first_name: dangerous_string
        )

        expect(address.to_s).not_to include(dangerous_string)
      end
    end
  end

  context 'address validators' do
    it 'runs through all configured validators during validation' do
      address = spree_addresses(:home)
      expect_any_instance_of(Spree::Addresses::PhoneValidator).to receive(:validate).with(address)
      address.valid?
    end
  end

  context 'require_phone?' do
    context 'when quick_checkout is true' do
      let(:address) do
        Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '30 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          quick_checkout: true
        )
      end

      it 'returns false' do
        expect(address.require_phone?).to be(false)
      end
    end

    context 'when quick_checkout is false' do
      let(:address) { Spree::Address.new(quick_checkout: false) }

      context 'and the store requires a phone' do
        before { @default_store.update!(preferred_address_requires_phone: true) }

        after { @default_store.update!(preferred_address_requires_phone: false) }

        it 'returns true' do
          expect(address.require_phone?).to be(true)
        end
      end

      context 'and the store does not require a phone' do
        before { @default_store.update!(preferred_address_requires_phone: false) }

        it 'returns false' do
          expect(address.require_phone?).to be(false)
        end
      end
    end

    context 'when there is no current store' do
      let(:address) { Spree::Address.new(quick_checkout: false) }

      before { allow(Spree::Current).to receive(:store).and_return(nil) }

      it 'falls back to the preference default' do
        expect(address.require_phone?).to be(false)
      end
    end
  end

  describe 'country_code= and state_code= writer methods' do
    let(:country) { Spree::Country.by_iso('US') }
    let!(:state) { Spree::State.resolve(country.iso, 'NY') }

    def address_without_country
      Spree::Address.new(first_name: 'John', last_name: 'Doe', address1: '1 Lovely Street', city: 'New York')
    end

    describe '#country_code=' do
      it 'sets country from ISO code on validation' do
        address = address_without_country
        address.country_code = 'US'
        address.valid?
        expect(address.country).to eq(country)
      end

      it 'is case-insensitive' do
        address = address_without_country
        address.country_code = 'us'
        address.valid?
        expect(address.country).to eq(country)
      end

      it 'clears the country when blank — a posted empty value means empty' do
        address = address_without_country
        address.country_code = 'FR'
        address.country_code = ''
        address.valid?
        expect(address.country).to be_nil
      end

      it 'sets country to nil when ISO is not found' do
        address = address_without_country
        address.country_code = 'XX'
        address.valid?
        expect(address.country).to be_nil
      end
    end

    describe '#state_code=' do
      it 'sets state from abbreviation on validation' do
        address = Spree::Address.new(
          first_name: 'John',
          last_name: 'Doe',
          address1: '31 Lovely Street',
          city: 'New York',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          country_code: country.iso,
          state_code: nil
        )
        address.state_code = 'NY'
        address.valid?
        expect(address.state).to eq(state)
      end

      it 'requires country to be set first' do
        address = address_without_country
        address.state_code = 'NY'
        address.valid?
        expect(address.state).to be_nil
      end

      it 'does nothing when abbreviation is blank' do
        address = Spree::Address.new(
          first_name: 'John',
          last_name: 'Doe',
          address1: '32 Lovely Street',
          city: 'New York',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          country_code: country.iso,
          state_code: nil
        )
        address.state_code = ''
        address.valid?
        expect(address.state).to be_nil
      end

      it 'sets state to nil when abbreviation is not found for country' do
        address = Spree::Address.new(
          first_name: 'John',
          last_name: 'Doe',
          address1: '33 Lovely Street',
          city: 'New York',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          country_code: country.iso,
          state_code: nil
        )
        address.state_code = 'XX'
        address.valid?
        expect(address.state).to be_nil
      end

      it 'only finds states belonging to the address country' do
        other_country = Spree::Country.by_iso('CA')
        other_state = Spree::State.new(abbr: 'NY', name: 'Not York', country_code: other_country.iso)

        address = Spree::Address.new(
          first_name: 'John',
          last_name: 'Doe',
          address1: '34 Lovely Street',
          city: 'New York',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          country_code: country.iso,
          state_code: nil
        )
        address.state_code = 'NY'
        address.valid?
        expect(address.state).to eq(state)
        expect(address.state).not_to eq(other_state)
      end
    end

    describe 'combined country_code and state_abbr' do
      it 'sets both country and state when both are provided' do
        address = address_without_country
        address.country_code = 'US'
        address.state_abbr = 'NY'
        address.valid?
        expect(address.country).to eq(country)
        expect(address.state).to eq(state)
      end

      it 'works with new address creation' do
        address = Spree::Address.new(
          first_name: 'John',
          last_name: 'Doe',
          address1: '123 Main St',
          city: 'New York',
          postal_code: '10001',
          phone: '555-1234',
          country_code: 'US',
          state_abbr: 'NY'
        )
        expect(address).to be_valid
        expect(address.country).to eq(country)
        expect(address.state).to eq(state)
      end

      it 'works with address update via assign_attributes' do
        address = spree_addresses(:home)
        address.assign_attributes(country_code: 'US', state_abbr: 'NY')
        address.valid?
        expect(address.country).to eq(country)
        expect(address.state).to eq(state)
      end
    end
  end

  # The pre-6.0 names stay callable until 6.3. Nothing in core calls
  # them, so without these they could break unnoticed.
  describe 'deprecated postal-code helpers' do
    it 'normalizes through the class-level shell' do
      expect(Spree::Deprecation).to receive(:warn).with(/normalize_zipcode/)

      expect(described_class.normalize_zipcode(' sw1a 1-aa ')).to eq('SW1A1AA')
    end

    it 'normalizes this address through the instance shell' do
      address = Spree::Address.new(
        first_name: 'John',
        last_name: 'Doe',
        address1: '35 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        company: 'Company',
        phone: '555-555-0199',
        postal_code: ' sw1a 1-aa '
      )
      expect(Spree::Deprecation).to receive(:warn).with(/normalized_zipcode/)

      expect(address.normalized_zipcode).to eq('SW1A1AA')
    end
  end

  describe '#require_postal_code?' do
    # The pre-6.0 name stays overridable until 6.3: a decorator's
    # require_zipcode? sits ahead of Spree::Address in the ancestry, so it
    # still decides. Otherwise the override would stop being called silently.
    it 'honors a host app override of the pre-6.0 require_zipcode?' do
      overridden = Class.new(Spree::Address) do
        def require_zipcode?
          false
        end
      end

      expect(overridden.new.require_postal_code?).to be(false)
    end
  end

  describe '.find_duplicate' do
    let(:country) { Spree::Country.by_iso('US') }
    let(:state) { Spree::State.new(abbr: 'NY', name: 'New York', country_code: country.iso) }
    let!(:address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        city: 'New York',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        country_code: country.iso,
        state_code: state.abbr,
        address1: '1 Dup Lane'
      )
    end

    it 'finds an address matching the given attributes' do
      attributes = address.attributes.symbolize_keys.slice(:first_name, :last_name, :address1, :city, :postal_code, :country_code, :state_code)

      expect(described_class.find_duplicate(attributes)).to eq(address)
    end

    it 'matches a state given by name rather than code' do
      attributes = address.attributes.symbolize_keys.
                   slice(:first_name, :last_name, :address1, :city, :postal_code, :country_code).
                   merge(state_name: 'New York')

      expect(described_class.find_duplicate(attributes)).to eq(address)
    end

    it 'ignores identity and timestamp keys' do
      attributes = address.attributes.symbolize_keys.
                   slice(:first_name, :last_name, :address1, :city, :postal_code, :country_code, :state_code).
                   merge(id: 0, created_at: 1.day.ago, updated_at: 1.day.ago)

      expect(described_class.find_duplicate(attributes)).to eq(address)
    end

    it 'does not match a deleted address' do
      address.update_column(:deleted_at, Time.current)
      attributes = address.attributes.symbolize_keys.slice(:first_name, :last_name, :address1, :city, :postal_code, :country_code, :state_code)

      expect(described_class.find_duplicate(attributes)).to be_nil
    end

    it 'returns nil when nothing matches' do
      expect(described_class.find_duplicate(address1: 'nowhere at all')).to be_nil
    end

    # The renamed columns are still accepted under their pre-6.0 write names,
    # and a query builder matches on the literal key rather than the alias.
    it 'matches attributes given under the legacy write names' do
      attributes = address.attributes.symbolize_keys.
                   slice(:address1, :city, :country_code, :state_code).
                   merge(firstname: address.first_name, lastname: address.last_name, zipcode: address.postal_code)

      expect(described_class.find_duplicate(attributes)).to eq(address)
    end
  end

  describe '#snapshot' do
    let(:customer) { spree_customers(:jane) }
    let(:address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '37 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer,
        label: 'Home'
      )
    end

    subject(:snapshot) { address.snapshot }

    it 'copies the address without an owner, so it stays out of the book it came from' do
      expect(snapshot.owner).to be_nil
      expect(snapshot.address1).to eq(address.address1)
      expect(snapshot.city).to eq(address.city)
      expect(snapshot.postal_code).to eq(address.postal_code)
    end

    it 'drops the label, which belongs to the entry in the book' do
      expect(snapshot.label).to be_nil
    end

    it 'is a new record' do
      expect(snapshot).to be_new_record
    end

    it 'lets two snapshots of the same labelled address be saved side by side' do
      expect(address.snapshot.save).to be(true)
      expect(address.snapshot.save).to be(true)
    end

    context 'of a company site' do
      let(:company) { Spree::Company.create!(name: 'Acme Logistics') }
      let(:address) do
        Spree::Address.create!(
          address1: '38 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          phone: '555-555-0199',
          label: 'Site 38',
          owner: company,
          company: nil,
          first_name: 'Dana',
          last_name: 'Reyes'
        )
      end

      it 'freezes the company line the owner was supplying' do
        expect(snapshot.company).to eq('Acme Logistics')
      end

      it 'keeps a line the entry stored for itself' do
        address.update!(company: 'Acme Logistics — Dock B')

        expect(snapshot.company).to eq('Acme Logistics — Dock B')
      end

      # A company site names the business, not a person, and the model exempts
      # it from needing a name. The copy has to stay exempt or placing the
      # order fails on a first name the site never had.
      context 'with no contact name on it' do
        let(:address) do
          Spree::Address.create!(
            address1: '39 Lovely Street',
            city: 'New York',
            country_code: 'US',
            state_code: 'NY',
            postal_code: '10118',
            company: 'Company',
            phone: '555-555-0199',
            label: 'Site 39',
            owner: company,
            first_name: nil,
            last_name: nil
          )
        end

        it 'is valid and saveable' do
          expect(snapshot).to be_valid
          expect(snapshot.save).to be(true)
        end

        it 'stays recognisably a business address' do
          expect(snapshot).to be_business_owned
        end
      end

      it 'keeps the copy out of the book it came from' do
        expect(snapshot.owner_id).to be_nil
        expect(snapshot.owner).to be_nil
        expect(company.addresses.reload).not_to include(snapshot.tap(&:save!))
      end
    end
  end

  describe '#duplicate_in_address_book' do
    let(:customer) { spree_customers(:jane) }
    let(:attributes) do
      { first_name: 'John', last_name: 'Doe', company: 'Company', address1: '1 Main St',
        address2: 'Northwest', city: 'New York', postal_code: '10001', state_code: 'NY',
        country_code: 'US', phone: '555-1212', alternative_phone: '555-1213' }
    end
    let!(:saved) { described_class.create!(attributes.merge(owner: customer)) }

    def build_for(owner, overrides = {})
      described_class.new(attributes.merge(overrides)).tap do |address|
        address.owner = owner
        address.valid?
      end
    end

    it 'finds the entry the book already holds' do
      expect(build_for(customer).duplicate_in_address_book).to eq(saved)
    end

    it 'ignores geocoding, which is derived from the address' do
      saved.update_columns(latitude: 40.7, longitude: -74.0)

      expect(build_for(customer).duplicate_in_address_book).to eq(saved)
    end

    it 'returns nil when the address differs' do
      expect(build_for(customer, address1: '2 Main St').duplicate_in_address_book).to be_nil
    end

    it 'returns nil for a deleted entry' do
      saved.update_column(:deleted_at, Time.current)

      expect(build_for(customer).duplicate_in_address_book).to be_nil
    end

    it 'never reaches into another owner\'s book' do
      expect(build_for(spree_customers(:sam)).duplicate_in_address_book).to be_nil
    end

    it 'returns nil without an owner' do
      expect(build_for(nil).duplicate_in_address_book).to be_nil
    end

    it 'does not match the address against itself' do
      expect(saved.duplicate_in_address_book).to be_nil
    end

    # The upgrade task copies the pre-6.0 foreign keys into codes and leaves
    # them populated, so comparing them would make every migrated entry differ
    # from every newly typed one and silently disable deduplication.
    it 'matches an entry still carrying the pre-6.0 country and state ids' do
      saved.update_columns(country_id: 42, state_id: 7)

      expect(build_for(customer).duplicate_in_address_book).to eq(saved)
    end

    # A label names the entry, not the place: "Dock A" and "Dock B" at one site
    # are two entries a company is entitled to keep.
    it 'does not match an entry filed under a different label' do
      saved.update!(label: 'Dock A')

      expect(build_for(customer, label: 'Dock B').duplicate_in_address_book).to be_nil
    end

    it 'matches an entry filed under the same label' do
      saved.update!(label: 'Dock A')

      expect(build_for(customer, label: 'Dock A').duplicate_in_address_book).to eq(saved)
    end

    it 'does not match when the request carries metadata the entry lacks' do
      built = build_for(customer)
      built.metadata = { 'gate_code' => '1234' }

      expect(built.duplicate_in_address_book).to be_nil
    end
  end
end
