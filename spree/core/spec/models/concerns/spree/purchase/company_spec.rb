require 'spec_helper'

RSpec.shared_examples 'a company host' do
  let(:store) { @default_store }
  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }

  describe '#resolved_company' do
    it 'prefers the node named on the sale' do
      Spree::CompanyMembership.create!(company: company, customer: record.customer)
      record.update!(company: company)

      expect(record.resolved_company).to eq(company)
    end

    context 'with no node named' do
      it 'resolves the one membership the buyer holds' do
        Spree::CompanyMembership.create!(company: company, customer: record.customer)

        expect(record.reload.resolved_company).to eq(company)
      end

      # Guessing here would invoice one business for another's purchase.
      it 'refuses to choose when the buyer holds several memberships' do
        Spree::CompanyMembership.create!(company: company, customer: record.customer)
        Spree::CompanyMembership.create!(
          company: Spree::Company.create!(name: 'Acme Corp 2', store: store),
          customer: record.customer
        )

        expect(record.reload.resolved_company).to be_nil
      end

      it 'resolves nothing for a guest' do
        record.update!(customer: nil)

        expect(record.resolved_company).to be_nil
      end

      # A customer carried over from an older multi-store install can still be
      # a member at a business this store does not trade as. Resolving to it
      # would hand this sale that company's registration and exemption
      # certificates.
      it 'ignores a membership belonging to another store' do
        elsewhere = Spree::Company.create!(name: 'Acme Corp 3', store: spree_stores(:other))
        Spree::CompanyMembership.new(
          company: elsewhere,
          customer: record.customer,
          role: elsewhere.buyer_role
        ).tap { |legacy| legacy.save!(validate: false) }

        expect(record.reload.resolved_company).to be_nil
      end

      # The foreign membership must not count towards "holds several" either —
      # otherwise it would suppress a resolution that is genuinely unambiguous
      # within this store.
      it 'still resolves the one membership in this store when another store has one too' do
        Spree::CompanyMembership.create!(company: company, customer: record.customer)
        elsewhere = Spree::Company.create!(name: 'Acme Corp 4', store: spree_stores(:other))
        Spree::CompanyMembership.new(
          company: elsewhere,
          customer: record.customer,
          role: elsewhere.buyer_role
        ).tap { |legacy| legacy.save!(validate: false) }

        expect(record.reload.resolved_company).to eq(company)
      end
    end
  end

  describe 'an explicitly named company the policy deactivates' do
    before do
      create(:company_membership, company: company, customer: record.customer)
      record.update!(company: company)
    end

    # Attribution, the address book and buyer process are not commercial
    # privileges: the named node stands. What an inactive company loses is
    # its agreements (Catalog.for_company) and its exemptions
    # (Tax::ResolveExemptions), gated where those are read.
    it 'keeps the named node while inactive' do
      with_company_activation_policy(inactive: [company]) do
        expect(record.resolved_company).to eq(company)
        expect(record.company_legal_entity).to eq(company)
        expect(record.b2b?).to be(true)
      end
    end
  end

  describe '#company_activation_missing?' do
    let(:approval_channel) { create(:channel, store: store, preferred_storefront_access: 'approval_required') }

    it 'is false away from the approval posture' do
      expect(record.company_activation_missing?).to be(false)
    end

    context 'on an approval_required channel' do
      before { record.update!(channel: approval_channel) }

      it 'is true when the sale resolves to no company' do
        expect(record.company_activation_missing?).to be(true)
      end

      it 'is false once the buyer resolves to an active company' do
        create(:company_membership, company: company, customer: record.customer)

        expect(record.reload.company_activation_missing?).to be(false)
      end

      it 'is true when the resolved company is not policy-active' do
        create(:company_membership, company: company, customer: record.customer)
        record.update!(company: company)

        with_company_activation_policy(inactive: [company]) do
          expect(record.company_activation_missing?).to be(true)
        end
      end

      # The company_id is validated when it is written, so a membership
      # revoked afterwards leaves a cart still naming a company the buyer no
      # longer belongs to. Completing on it would take that business's
      # exemptions.
      it 'is true when the buyer lost standing over the company it names' do
        membership = create(:company_membership, company: company, customer: record.customer)
        record.update!(company: company)
        membership.destroy!

        expect(record.reload.company_activation_missing?).to be(true)
      end
    end
  end

  describe '#company_legal_entity' do
    it 'reads through the resolved node to its legal entity' do
      division = Spree::Company.create!(name: 'Acme Corp 5', store: store, kind: 'division', parent: company)
      Spree::CompanyMembership.create!(company: division, customer: record.customer)

      expect(record.reload.company_legal_entity).to eq(company)
    end

    it 'is nil for a consumer sale' do
      expect(record.company_legal_entity).to be_nil
    end
  end

  describe 'the node must belong to the same store' do
    it 'refuses a node from another store' do
      elsewhere = Spree::Company.create!(name: 'Acme Corp 6', store: spree_stores(:other))

      record.company = elsewhere

      expect(record).not_to be_valid
      expect(record.errors[:company]).to be_present
    end
  end

  describe '#b2b?' do
    it 'is true once a node resolves' do
      Spree::CompanyMembership.create!(company: company, customer: record.customer)

      expect(record.reload).to be_b2b
    end

    it 'is false otherwise' do
      expect(record).not_to be_b2b
    end
  end
end

RSpec.describe Spree::Purchase::Company do
  use_record_fixtures

  let(:customer) { spree_customers(:jane) }

  # A placed order's tax has to stay explainable, so it answers from what it was
  # stamped with — otherwise adding this buyer to a company later would reach
  # back and exempt a sale that legitimately charged tax.
  describe 'a completed order' do
    let(:store) { @default_store }
    let(:order) { spree_orders(:placed).tap { |order| order.update!(customer: customer) } }

    it 'does not acquire a company it was never placed for' do
      expect(order.b2b?).to be(false)

      Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 7', store: store), customer: customer)

      expect(Spree::Order.find(order.id).b2b?).to be(false)
      expect(Spree::Order.find(order.id).resolved_company).to be_nil
    end

    it 'keeps the node it was stamped with' do
      company = Spree::Company.create!(name: 'Acme Corp 8', store: store)
      order.update_columns(company_id: company.id)

      expect(Spree::Order.find(order.id).resolved_company).to eq(company)
    end

    # A placed order is history: deactivating the company later must not
    # rewrite which business the sale was for.
    it 'keeps the stamped node even when the policy deactivates it' do
      company = create(:company, store: store)
      order.update_columns(company_id: company.id)

      with_company_activation_policy(inactive: [company]) do
        expect(Spree::Order.find(order.id).resolved_company).to eq(company)
      end
    end

    it 'does not lose it when the buyer later joins a second company' do
      company = Spree::Company.create!(name: 'Acme Corp 9', store: store)
      order.update_columns(company_id: company.id)
      Spree::CompanyMembership.create!(company: company, customer: customer)
      Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 10', store: store), customer: customer)

      expect(Spree::Order.find(order.id).resolved_company).to eq(company)
    end
  end

  # Standing is checked where the storefront writes — the cart. An order's
  # company arrives from completion (already validated) or from staff.
  describe 'standing over the named node' do
    let(:store) { @default_store }
    let(:company) { Spree::Company.create!(name: 'Acme Corp 11', store: store) }
    let(:cart) { spree_carts(:empty).tap { |cart| cart.update!(customer: customer) } }

    it 'refuses a cart naming a node the buyer has no standing over' do
      cart.company = company

      expect(cart).not_to be_valid
      expect(cart.errors[:company]).to be_present
    end

    it 'accepts a node the buyer is a member of' do
      Spree::CompanyMembership.create!(company: company, customer: customer)
      cart.company = company

      expect(cart).to be_valid
    end

    # Membership at a node covers everything below it.
    it 'accepts a descendant of the membership node' do
      Spree::CompanyMembership.create!(company: company, customer: customer)
      division = Spree::Company.create!(name: 'Acme Corp 12', store: store, kind: 'division', parent: company)
      cart.company = division

      expect(cart).to be_valid
    end

    it 'refuses an ancestor of the membership node' do
      division = Spree::Company.create!(name: 'Acme Corp 13', store: store, kind: 'division', parent: company)
      Spree::CompanyMembership.create!(company: division, customer: customer)
      cart.company = company

      expect(cart).not_to be_valid
    end

    # Company ids are not secrets — they appear in responses and invite links
    # — so a token-authorized guest cart must not be able to claim one and
    # ride its tax exemptions and catalog prices through checkout.
    it 'refuses a company on a guest cart' do
      guest_cart = spree_carts(:other_empty).tap { |cart| cart.update!(customer: nil) }
      guest_cart.company = company

      expect(guest_cart).not_to be_valid
      expect(guest_cart.errors[:company]).to be_present
    end

    it 'does not re-run once the node is stamped' do
      Spree::CompanyMembership.create!(company: company, customer: customer)
      cart.update!(company: company)
      customer.company_memberships.destroy_all

      cart.customer_note = 'unrelated change'

      expect(cart).to be_valid
    end

    it 'lets staff name a node on an order without a membership' do
      order = spree_orders(:empty).tap { |order| order.update!(customer: customer) }
      order.company = company

      expect(order).to be_valid
    end

    # Standing is checked when the node is written and nothing clears the
    # column when it ends, so the cart asks again on every read — a removed
    # member must not keep acting as the company through a cart they named it
    # on while they still belonged.
    context 'once the buyer loses standing over the named node' do
      let(:membership) { Spree::CompanyMembership.create!(company: company, customer: customer) }

      before do
        membership
        cart.update!(company: company)
        Spree::TaxIdentifier.create!(kind: 'eu_vat', value: 'DE100000016', owner: company)
      end

      it 'stops resolving the node, its registration and its catalog prices' do
        product = spree_products(:shirt).tap { |product| product.update!(prices: [{ currency: 'USD', amount: 50 }]) }
        price_list = Spree::PriceList.create!(name: 'Price List 1', store: store, status: 'active')
        Spree::Price.create!(variant: product.default_variant, currency: cart.currency, amount: 5, price_list: price_list)
        Spree::CatalogAssignment.create!(
          catalog: Spree::Catalog.create!(name: 'Wholesale Catalog 1', active: true, store: store, price_list: price_list),
          assignable: company
        )
        price = -> { Spree::Pricing::PriceResolution.call(Spree::Pricing::Context.from_order(product.default_variant, cart.reload)).amount }

        expect(price.call).to eq(5)
        expect(cart.resolved_tax_identifier).to be_present

        membership.destroy!

        expect(cart.reload.resolved_company).to be_nil
        expect(cart).not_to be_b2b
        expect(cart.resolved_tax_identifier).to be_nil
        expect(price.call).to eq(50)
      end

      # The cart was prepared for one business; resolving it to another the
      # buyer still belongs to would invoice that one for it.
      it 'does not fall back to a membership the buyer still holds' do
        Spree::CompanyMembership.create!(company: Spree::Company.create!(name: 'Acme Corp 14', store: store), customer: customer)
        membership.destroy!

        expect(cart.reload.resolved_company).to be_nil
      end

      it 'resolves the node again when standing returns' do
        membership.destroy!
        Spree::CompanyMembership.create!(company: company, customer: customer)

        expect(cart.reload.resolved_company).to eq(company)
      end
    end

    it 'keeps the node staff named on an order without a membership' do
      order = spree_orders(:empty).tap { |order| order.update!(customer: customer, company: company) }

      expect(order.reload.resolved_company).to eq(company)
    end

    # Buying for a company is `write_company_carts`, not standing alone.
    context 'with a company role that cannot buy' do
      let(:viewer) { company.roles.create!(name: 'viewer', permissions: %w[read_company_profile]) }

      before { Spree::CompanyMembership.create!(company: company, customer: customer, role: viewer) }

      it 'refuses a cart naming the node' do
        cart.company = company

        expect(cart).not_to be_valid
        expect(cart.errors[:company]).to be_present
      end

      it 'does not resolve the node when the cart names none' do
        expect(cart.reload.resolved_company).to be_nil
      end

      it 'resolves the one company the buyer may buy for' do
        other = Spree::Company.create!(name: 'Acme Corp 15', store: store)
        Spree::CompanyMembership.create!(company: other, customer: customer)

        expect(cart.reload.resolved_company).to eq(other)
      end
    end

    # Distinct from :invalid so a storefront can tell "not yours" from "not
    # yet activated" — the awaiting-approval state the registration flow
    # renders.
    it 'refuses an inactive company with a distinct error' do
      create(:company_membership, company: company, customer: customer)

      with_company_activation_policy(inactive: [company]) do
        cart.company = company

        expect(cart).not_to be_valid
        expect(cart.errors.details[:company]).to include(error: :not_active)
      end
    end
  end

  context 'included in Spree::Cart' do
    let(:record) { spree_carts(:empty).tap { |cart| cart.update!(customer: customer) } }

    it_behaves_like 'a company host'
  end

  context 'included in Spree::Order' do
    let(:record) { spree_orders(:empty).tap { |order| order.update!(customer: customer) } }

    it_behaves_like 'a company host'
  end
end
