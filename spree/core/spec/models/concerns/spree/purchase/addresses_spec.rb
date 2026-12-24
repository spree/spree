require 'spec_helper'

# Shared battery for Spree::Purchase::Addresses, run against BOTH hosts.
# Checkout moved from Order to Cart once already and silently lost this
# behavior (dedup, default promotion, ownership guard) — the shared examples
# exist so it cannot happen again without a red suite.
RSpec.shared_examples 'an addresses host' do
  let(:store) { @default_store }
  let(:user) { spree_customers(:jane) }

  let(:address_attributes) do
    {
      first_name: 'John',
      last_name: 'Doe',
      company: 'Company',
      address1: '1 Lovely Street',
      address2: 'Northwest',
      city: 'New York',
      country_code: 'US',
      state_code: 'NY',
      postal_code: '10118',
      phone: '555-555-0199',
      alternative_phone: '555-555-0199',
      owner: nil
    }
  end

  describe '#ship_address_attributes=' do
    it 'creates a new address owned by the record user' do
      record.ship_address_attributes = address_attributes

      expect(record.ship_address).to be_persisted
      expect(record.ship_address.owner).to eq(user)
    end

    it 'reuses an identical existing address instead of creating a duplicate' do
      existing = Spree::Address.create!(address_attributes.merge(owner: user))

      expect do
        record.ship_address_attributes = address_attributes.merge(owner: user)
      end.not_to change(Spree::Address, :count)

      expect(record.ship_address).to eq(existing)
    end

    it 'updates an editable saved address in place when an id is given' do
      saved = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )

      record.ship_address_attributes = { id: saved.id, first_name: 'Renamed' }

      expect(record.ship_address.id).to eq(saved.id)
      expect(saved.reload.first_name).to eq('Renamed')
    end

    it 'promotes the address to the user default ship address' do
      record.ship_address_attributes = address_attributes

      expect(user.ship_address).to eq(record.ship_address)
    end

    it 'does not promote a quick-checkout wallet address to the user default' do
      record.ship_address_attributes = address_attributes.merge(quick_checkout: true)

      expect(user.ship_address).to be_nil
    end

    # Reuse means "an address this buyer already owns". A guest owns none, so
    # the ownerless rows around them — other guests' cart addresses, and the
    # snapshots placed orders keep — must stay out of reach.
    context 'on a guest record' do
      it 'writes its own row rather than reusing an ownerless one' do
        ownerless = Spree::Address.create!(address_attributes)

        guest_record.ship_address_attributes = address_attributes

        expect(guest_record.ship_address).to be_persisted
        expect(guest_record.ship_address.id).not_to eq(ownerless.id)
      end

      it 'ignores an id naming an ownerless address it does not hold' do
        ownerless = Spree::Address.create!(address_attributes)

        guest_record.ship_address_attributes = { id: ownerless.id, first_name: 'Renamed' }

        expect(guest_record.ship_address.id).not_to eq(ownerless.id)
        expect(ownerless.reload.first_name).not_to eq('Renamed')
      end

      # The row already in the slot is the one address a guest owns, so a
      # correction edits it rather than leaving it behind carrying someone's
      # name and street.
      it 'edits the row already in the slot' do
        guest_record.update!(ship_address_attributes: address_attributes)
        own = guest_record.ship_address

        expect do
          guest_record.update!(ship_address_attributes: address_attributes.merge(address1: '2 Other Street'))
        end.not_to change(Spree::Address, :count)

        expect(guest_record.ship_address.id).to eq(own.id)
        expect(own.reload.address1).to eq('2 Other Street')
      end

      it 'accepts a partial payload naming the row it holds' do
        guest_record.update!(ship_address_attributes: address_attributes)
        own = guest_record.ship_address

        expect(guest_record.update(ship_address_attributes: { id: own.id, zipcode: '10118' })).to be(true)
        expect(own.reload.zipcode).to eq('10118')
        expect(own.reload.address1).to eq(address_attributes[:address1])
      end

      # use_shipping points both slots at one row; editing it for billing
      # would move the parcel as well as the invoice.
      it 'does not edit a row the other slot points at too' do
        guest_record.update!(ship_address_attributes: address_attributes)
        guest_record.update!(use_shipping: true)
        shared = guest_record.reload.ship_address
        expect(guest_record.bill_address_id).to eq(shared.id)

        guest_record.use_shipping = false
        guest_record.update!(bill_address_attributes: address_attributes.merge(address1: '2 Other Street'))

        expect(guest_record.bill_address.id).not_to eq(shared.id)
        expect(shared.reload.address1).to eq(address_attributes[:address1])
      end
    end
  end

  describe '#bill_address_attributes=' do
    it 'promotes the address to the user default bill address' do
      record.bill_address_attributes = address_attributes

      expect(user.bill_address).to eq(record.bill_address)
    end
  end

  describe '#ship_address_id= / #bill_address_id=' do
    let(:own_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '2 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end
    let(:foreign_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '3 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: spree_customers(:sam)
      )
    end

    it 'accepts an address owned by the record user' do
      record.ship_address_id = own_address.id

      expect(record.ship_address_id).to eq(own_address.id)
    end

    it 'refuses an address owned by another user' do
      record.ship_address_id = foreign_address.id

      expect(record.ship_address_id).to be_nil
    end

    it 'refuses any address for a guest record' do
      guest_record.ship_address_id = own_address.id

      expect(guest_record.ship_address_id).to be_nil
    end

    # A purchase for a company ships to that company's sites, so its address
    # book is selectable alongside the buyer's own.
    context 'when the purchase is for a company' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
      let(:division) { Spree::Company.create!(name: 'Acme Corp 2', store: store, kind: 'division', parent: company) }
      let(:company_address) do
        Spree::Address.create!(
          address1: '4 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 4',
          owner: company
        )
      end

      before { Spree::CompanyMembership.create!(company: company, customer: user) }

      it 'accepts an address from the company book' do
        record.company = company
        record.ship_address_id = company_address.id

        expect(record.ship_address_id).to eq(company_address.id)
      end

      it 'accepts an address from the company book for billing too' do
        record.company = company
        record.bill_address_id = company_address.id

        expect(record.bill_address_id).to eq(company_address.id)
      end

      it 'refuses another company\'s book for billing' do
        record.company = company
        record.bill_address_id = Spree::Address.create!(
          address1: '5 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 5',
          owner: Spree::Company.create!(name: 'Acme Corp 3', store: store)
        ).id

        expect(record.bill_address_id).to be_nil
      end

      # The same self-and-ancestors chain the node's default address is
      # prefilled from: a division may ship to the headquarters it inherits.
      it 'accepts an address from an ancestor of the purchase node' do
        Spree::CompanyMembership.create!(company: division, customer: user)
        record.company = division
        record.ship_address_id = company_address.id

        expect(record.ship_address_id).to eq(company_address.id)
      end

      # The storefront names the company; a sole membership is not taken as
      # a choice the buyer never made.
      it 'refuses the company book until the purchase names the company' do
        record.ship_address_id = company_address.id

        expect(record.ship_address_id).to be_nil
        expect(record.selectable_addresses).not_to include(company_address)
      end

      it 'refuses a company book to a buyer with no standing anywhere' do
        outsider = spree_carts(:empty).tap { |cart| cart.update!(customer: spree_customers(:ana)) }
        outsider.ship_address_id = company_address.id

        expect(outsider.ship_address_id).to be_nil
      end

      it 'refuses the book of a company the purchase is not for' do
        other = Spree::Company.create!(name: 'Acme Corp 4', store: store)
        record.company = company
        record.ship_address_id = Spree::Address.create!(
          address1: '6 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 6',
          owner: other
        ).id

        expect(record.ship_address_id).to be_nil
      end

      # Ancestors, not descendants: a purchase for the parent has no claim on
      # a division's own sites.
      it 'refuses a descendant node address' do
        record.company = company
        record.ship_address_id = Spree::Address.create!(
          address1: '7 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 7',
          owner: division
        ).id

        expect(record.ship_address_id).to be_nil
      end
    end
  end

  describe '#selectable_address' do
    let(:own_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '8 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end

    it 'accepts a prefixed id as well as a raw one' do
      expect(record.selectable_address(own_address.prefixed_id)).to eq(own_address)
      expect(record.selectable_address(own_address.id)).to eq(own_address)
    end

    it 'answers nil for a blank id' do
      expect(record.selectable_address(nil)).to be_nil
      expect(record.selectable_address('')).to be_nil
    end

    it 'answers nil for another customer\'s address' do
      expect(record.selectable_address(Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '9 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: spree_customers(:sam)
      ).id)).to be_nil
    end

    context 'when the entry has been retired' do
      it 'answers nil for a retired entry of the buyer\'s own book' do
        own_address.update_column(:deleted_at, Time.current)

        expect(record.selectable_address(own_address.id)).to be_nil
        expect(record.selectable_address(own_address.prefixed_id)).to be_nil
      end

      it 'answers nil for a retired company site' do
        company = Spree::Company.create!(name: 'Acme Corp 5', store: store)
        Spree::CompanyMembership.create!(company: company, customer: user)
        site = Spree::Address.create!(
          address1: '10 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 10',
          owner: company
        )
        record.company = company
        site.update_column(:deleted_at, Time.current)

        expect(record.selectable_address(site.id)).to be_nil
        expect(record.selectable_address(site.prefixed_id)).to be_nil
      end

      it 'refuses a retired company site on the writers too' do
        company = Spree::Company.create!(name: 'Acme Corp 6', store: store)
        Spree::CompanyMembership.create!(company: company, customer: user)
        site = Spree::Address.create!(
          address1: '11 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 11',
          owner: company
        )
        record.company = company
        site.update_column(:deleted_at, Time.current)

        record.ship_address_id = site.id
        record.bill_address_id = site.id

        expect(record.ship_address_id).to be_nil
        expect(record.bill_address_id).to be_nil
        expect(record.selectable_addresses).not_to include(site)
      end
    end
  end

  describe '#selectable_addresses' do
    let!(:own_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '12 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end
    let!(:foreign_address) do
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
        owner: spree_customers(:sam)
      )
    end

    it 'lists the buyer\'s own book and nobody else\'s' do
      expect(record.selectable_addresses).to include(own_address)
      expect(record.selectable_addresses).not_to include(foreign_address)
    end

    it 'is empty for a guest' do
      expect(guest_record.selectable_addresses).to be_empty
    end

    it 'omits an address in a country the purchase\'s market does not sell to' do
      germany = Spree::Country.by_iso('DE')
      record.market = Spree::Market.create!(
        name: 'Market 1',
        currency: 'USD',
        default_locale: 'en',
        store: store,
        countries: [germany]
      )
      german_address = Spree::Address.create!(
        address_attributes.merge(owner: user, city: 'Berlin', country_code: 'DE', state_code: 'BE', postal_code: '10115')
      )

      expect(record.selectable_addresses).to include(german_address)
      expect(record.selectable_addresses).not_to include(own_address)
    end

    context 'when the purchase is for a company' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 7', store: store) }
      let(:division) { Spree::Company.create!(name: 'Acme Corp 8', store: store, kind: 'division', parent: company) }
      let!(:headquarters_address) do
        Spree::Address.create!(
          address1: '14 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 14',
          owner: company
        )
      end
      let!(:division_address) do
        Spree::Address.create!(
          address1: '15 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 15',
          owner: division
        )
      end

      before do
        Spree::CompanyMembership.create!(company: company, customer: user)
        record.company = division
      end

      it 'adds the node\'s own sites and the ones it inherits' do
        expect(record.selectable_addresses).to include(own_address, headquarters_address, division_address)
      end

      it 'omits a company the purchase is not for' do
        other_address = Spree::Address.create!(
          address1: '16 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 16',
          owner: Spree::Company.create!(name: 'Acme Corp 9', store: store)
        )

        expect(record.selectable_addresses).not_to include(other_address)
      end

      it 'omits a retired site' do
        headquarters_address.update_column(:deleted_at, Time.current)

        expect(record.selectable_addresses).not_to include(headquarters_address)
      end
    end
  end

  describe '#clone_shipping_address' do
    it 'copies the ship address onto the bill address and the user default' do
      ship_address = Spree::Address.create!(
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
      record.ship_address = ship_address

      record.clone_shipping_address

      expect(record.bill_address).to eq(ship_address)
      expect(user.bill_address).to eq(ship_address)
    end
  end

  describe '#assign_default_addresses!' do
    let(:default_bill) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '18 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end
    let(:default_ship) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '19 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end

    before do
      user.update!(bill_address: default_bill, ship_address: default_ship)
    end

    it 'fills both addresses from the user defaults' do
      record.assign_default_addresses!

      expect(record.bill_address.id).to eq(default_bill.id)
      expect(record.ship_address.id).to eq(default_ship.id)
    end

    it 'skips the ship address for an all-digital record' do
      allow(record).to receive(:digital?).and_return(true)

      record.assign_default_addresses!

      expect(record.ship_address).to be_nil
    end

    it 'still assigns the ship address to an empty record — items usually arrive after the address' do
      record.assign_default_addresses!

      expect(record.ship_address).to be_present
    end
  end

  describe '#shipping_address_required?' do
    let(:shipping_method) { instance_double(Spree::DeliveryMethod, requires_address?: true) }
    let(:pickup_method) { instance_double(Spree::DeliveryMethod, requires_address?: false) }

    def fulfillment_with(delivery_method, canceled: false)
      instance_double(Spree::Fulfillment, delivery_method: delivery_method, canceled?: canceled)
    end

    context 'with delivery methods selected' do
      it 'is false when every selected method delivers without an address' do
        allow(record).to receive(:fulfillments).and_return([fulfillment_with(pickup_method)])

        expect(record.shipping_address_required?).to be false
      end

      it 'is true when any selected method requires one' do
        allow(record).to receive(:fulfillments)
          .and_return([fulfillment_with(pickup_method), fulfillment_with(shipping_method)])

        expect(record.shipping_address_required?).to be true
      end

      it 'ignores a canceled fulfillment that would have shipped' do
        fulfillments = [fulfillment_with(pickup_method), fulfillment_with(shipping_method, canceled: true)]
        allow(record).to receive(:fulfillments).and_return(fulfillments)

        expect(record.shipping_address_required?).to be false
      end
    end

    context 'before any selection' do
      let!(:store_shipping_method) do
        Spree::DeliveryMethod.create!(
          name: 'UPS Ground 1',
          calculator: Spree::Calculator::Shipping::FlatRate.new(preferred_amount: 10),
          store: store
        )
      end

      def add_line_item(variant)
        Spree::LineItem.create!("#{record.model_name.element}": record, variant: variant, quantity: 1, price: 10)
      end

      it 'is false for an empty record' do
        expect(record.shipping_address_required?).to be false
      end

      it 'is true when an item can only be fulfilled by an address-requiring type' do
        add_line_item(spree_variants(:shirt))

        expect(record.reload.shipping_address_required?).to be true
      end

      it 'is false when merchant pickup intent is expressed' do
        add_line_item(spree_variants(:shirt))
        record.preferred_stock_location_id = Spree::StockLocation.create!(
          name: 'Location 1',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          pickup_enabled: true
        ).id

        expect(record.shipping_address_required?).to be false
      end

      # Staff drafts may name a shipping warehouse as a routing preference.
      it 'is true when the preferred location does not offer pickup' do
        add_line_item(spree_variants(:shirt))
        record.reload.preferred_stock_location_id = Spree::StockLocation.create!(
          name: 'Location 2',
          country_code: 'US',
          state_code: 'NY',
          active: true,
          backorderable_default: true,
          propagate_all_variants: false,
          pickup_enabled: false
        ).id

        expect(record.shipping_address_required?).to be true
      end

      it 'is false when every item belongs to an address-free profile' do
        product = Spree::Product.create!(
          name: 'E-book',
          status: 'active',
          store: store,
          track_inventory: false,
          delivery_profile: Spree::DeliveryProfiles::Digital.find_or_create_by!(store: store, name: 'Digital')
        )
        add_line_item(product.default_variant)

        expect(record.reload.shipping_address_required?).to be false
      end
    end
  end

  describe '#shipping_eq_billing_address?' do
    it 'compares the two addresses' do
      address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '20 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
      record.ship_address = address
      record.bill_address = address
      expect(record.shipping_eq_billing_address?).to be(true)

      record.bill_address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '21 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
      expect(record.shipping_eq_billing_address?).to be(false)
    end
  end

  describe 'mass attribute assignment for bill_address_id, ship_address_id' do
    let(:address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '22 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end

    it 'is able to mass assign bill_address_id' do
      record.update(bill_address_id: address.id)
      expect(record.bill_address_id).to eq address.id
    end

    it 'is able to mass assign ship_address_id' do
      record.update(ship_address_id: address.id)
      expect(record.ship_address_id).to eq address.id
    end
  end

  describe 'same bill & ship addresses' do
    it 'has equal ids when both ids are set' do
      address = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '23 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
      record.update!(bill_address_id: address.id, ship_address_id: address.id)

      expect(record.bill_address_id).to eq record.ship_address_id
    end
  end

  describe 'editing an address locked by a completed order' do
    let(:address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '24 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end
    let!(:completed_order) { spree_orders(:placed).tap { |order| order.update!(customer: user, ship_address: address) } }

    it 'creates a new address with the updated attributes' do
      expect(
        record.update(
          bill_address_attributes: {
            first_name: 'New name',
            **address.attributes.except(
              'first_name', 'created_at', 'updated_at', 'deleted_at', 'quick_checkout',
              'metadata', 'latitude', 'longitude', 'preferences'
            )
          }
        )
      ).to be_truthy

      expect(record.bill_address_id).not_to eq address.id
      expect(record.bill_address.first_name).to eq 'New name'
    end
  end

  describe 'destroying the purchase' do
    let(:company) { Spree::Company.create!(name: 'Acme Corp 10', store: store) }
    let(:company_address) do
      Spree::Address.create!(
        address1: '25 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        label: 'Site 25',
        owner: company
      )
    end
    let(:own_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '26 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: user
      )
    end

    before { Spree::CompanyMembership.create!(company: company, customer: user) }

    it 'keeps a company site the purchase was shipping to' do
      record.update!(company: company)
      record.ship_address_id = company_address.id
      record.save!

      record.destroy

      expect(company_address.reload.deleted_at).to be_nil
    end

    it "keeps an entry from the buyer's own book" do
      record.bill_address_id = own_address.id
      record.save!

      record.destroy

      expect(own_address.reload.deleted_at).to be_nil
    end

    it 'destroys the ownerless row it keeps for itself' do
      snapshot = Spree::Address.create!(address_attributes)
      record.update!(ship_address: snapshot)

      record.destroy

      expect(Spree::Address.where(id: snapshot.id)).to be_empty
    end
  end
end

RSpec.describe Spree::Purchase::Addresses do
  use_record_fixtures

  let(:store) { @default_store }
  let(:user) { spree_customers(:jane) }

  context 'included in Spree::Cart' do
    let(:record) { spree_carts(:empty).tap { |cart| cart.update!(customer: user, ship_address: nil, bill_address: nil) } }
    let(:guest_record) { spree_carts(:other_empty).tap { |cart| cart.update!(customer: nil) } }

    it_behaves_like 'an addresses host'

    describe 'after the buyer loses standing over the cart\'s company' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 11', store: store) }
      let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user) }
      let!(:company_address) do
        Spree::Address.create!(
          address1: '27 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 27',
          owner: company
        )
      end

      before do
        record.update!(company: company)
        membership.destroy!
      end

      it 'refuses an entry from the company book' do
        expect(record.selectable_address(company_address.id)).to be_nil
      end

      it 'drops the company book from the listing' do
        expect(record.selectable_addresses).not_to include(company_address)
      end

      it 'still offers the buyer their own book' do
        own = Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '28 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          owner: user
        )

        expect(record.selectable_addresses).to include(own)
      end
    end

    # Carts expose only use_shipping through the API — the ship→bill clone
    # is the one wired as a callback.
    describe 'use_shipping clone callback' do
      it 'clones the ship address onto the bill address when truthy' do
        record.ship_address = Spree::Address.create!(
          first_name: 'John',
          last_name: 'Doe',
          address1: '29 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          owner: user
        )
        record.use_shipping = true
        record.valid?

        expect(record.bill_address).to eq(record.ship_address)
      end
    end
  end

  context 'included in Spree::Order' do
    let(:record) { spree_orders(:empty).tap { |order| order.update!(customer: user, ship_address: nil, bill_address: nil) } }
    let(:guest_record) { spree_orders(:other_empty).tap { |order| order.update!(customer: nil, email: 'guest@example.com') } }

    it_behaves_like 'an addresses host'

    # An order's authority is the staff credential that created it, or the
    # cart that was validated at completion — never a membership that can be
    # revoked out from under it, so a past sale stays readable.
    describe 'after the buyer loses standing over the order\'s company' do
      let(:company) { Spree::Company.create!(name: 'Acme Corp 12', store: store) }
      let!(:membership) { Spree::CompanyMembership.create!(company: company, customer: user) }
      let!(:company_address) do
        Spree::Address.create!(
          address1: '30 Lovely Street',
          city: 'New York',
          country_code: 'US',
          state_code: 'NY',
          postal_code: '10118',
          company: 'Company',
          phone: '555-555-0199',
          label: 'Site 30',
          owner: company
        )
      end

      before do
        record.update!(company: company)
        membership.destroy!
      end

      it 'keeps the company book reachable' do
        expect(record.selectable_address(company_address.id)).to eq(company_address)
        expect(record.selectable_addresses).to include(company_address)
      end
    end

    describe 'use_billing clone callback (deprecated bridge, removed in 6.3)' do
      let(:order) { Spree::Order.new(customer: spree_customers(:sam)) }

      before do
        allow(Spree::Deprecation).to receive(:warn)
        order.bill_address = spree_addresses(:home)
        order.ship_address = nil
      end

      %w[true 1].push(true).each do |truthy_value|
        context "with #{truthy_value.inspect}" do
          before { order.use_billing = truthy_value }

          it 'clones the bill address to the ship address' do
            order.valid?
            expect(order.ship_address).to eq(order.bill_address)
          end
        end
      end

      context "with something other than a 'truthful' value" do
        before { order.use_billing = '0' }

        it 'does not clone the bill address to the shipping' do
          order.valid?
          expect(order.ship_address).to be_nil
          expect(Spree::Deprecation).to have_received(:warn).with(/use_billing is deprecated/)
        end
      end

      it 'has equal ids when use_billing is active at create' do
        address = spree_addresses(:office)
        order = Spree::Order.create!(
          email: 'buyer@example.com', use_billing: true, bill_address_id: address.id, ship_address_id: nil
        ).reload

        expect(order.bill_address_id).to eq order.ship_address_id
      end
    end
  end
end
