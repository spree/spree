require 'spec_helper'

module Spree
  describe Locales::SetFallbackLocaleForStore do
    use_record_fixtures :catalog

    let(:command) { described_class.new }

    describe '#call' do
      let(:store) do
        Spree::Store.create!(
          name: 'Other Store 1',
          code: 'other-1',
          url: 'other1.example.com',
          mail_from_address: 'no-reply@example.com',
          default_currency: 'USD',
          supported_currencies: 'USD,EUR,GBP',
          default_locale: 'pl',
          supported_locales: 'en,de,pl'
        )
      end
      let(:product) { spree_products(:shirt).tap { |product| product.update!(name: 'test') } }

      let(:name_en) { 'name en' }
      let(:name_pl) { 'name pl' }

      let!(:translation_en) { product.translations.find_or_create_by(locale: 'en') { |e| e.name = name_en } }
      let!(:translation_pl) { product.translations.find_or_create_by(locale: 'pl') { |e| e.name = name_pl } }

      before { command.call(store: store) }

      context 'when translatable object does not have a translation in the requested locale' do
        it 'sets mobility to retrieve value in the fallback locale' do
          name = I18n.with_locale(:de) { product.name }
          expect(name).to eq(name_pl)
        end
      end

      context 'when translatable object has a translation in the requested locale' do
        let(:name_de) { 'name de' }
        let!(:translation_de) { product.translations.find_or_create_by(locale: 'de') { |e| e.name = name_de } }

        it 'sets mobility to retrieve value directly' do
          name = I18n.with_locale(:de) { product.name }
          expect(name).to eq(name_de)
        end
      end

      context 'when the requested locale is a regional variant not in supported_locales_list' do
        # Regression: a locale like `pt-BR` (not configured on the store, but
        # now selectable in the markets locale picker) must still fall back to
        # the store default rather than returning nil.
        it 'falls back to the store default locale' do
          name = Mobility.with_locale(:'pt-BR') { product.name }
          expect(name).to eq(name_pl)
        end
      end
    end
  end
end
