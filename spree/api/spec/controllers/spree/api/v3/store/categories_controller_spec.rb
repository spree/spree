require 'spec_helper'

RSpec.describe Spree::Api::V3::Store::CategoriesController, type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store'
  let!(:category) { Spree::Category.create!(name: 'Category 1', channels: [store.default_channel]) }
  let!(:child_category) { Spree::Category.create!(name: 'Category 2', parent: category, channels: [store.default_channel]) }
  let!(:grandchild_category) { Spree::Category.create!(name: 'Category 3', parent: child_category, channels: [store.default_channel]) }
  let!(:other_store) { spree_stores(:other) }
  let!(:other_store_category) { Spree::Category.create!(name: 'Category 4', store: other_store, channels: [other_store.default_channel]) }

  before do
    request.headers['X-Spree-Api-Key'] = api_key.token
  end

  after do
    I18n.locale = store.default_locale
  end

  describe 'GET #index' do
    it 'returns a page of the current store\'s categories with their public attributes', :aggregate_failures do
      get :index

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to include(category.prefixed_id, child_category.prefixed_id)
      expect(json_response['data'].pluck('id')).not_to include(other_store_category.prefixed_id)
      expect(json_response['meta']).to include('page', 'limit', 'count', 'pages')

      category_data = json_response['data'].find { |t| t['id'] == category.prefixed_id }
      expect(category_data).to include('name', 'permalink', 'position', 'depth')
      expect(category_data).to include('parent_id', 'children_count')
      expect(category_data).not_to include('lft', 'rgt')
    end

    # `q=Category` and `q[]=Category` arrive as a String and an Array.
    it 'ignores a q that is not a hash' do
      get :index, params: { q: 'Category' }

      expect(response).to have_http_status(:ok)
      expect(json_response['data'].pluck('id')).to include(category.prefixed_id, child_category.prefixed_id)

      get :index, params: { q: ['Category'] }

      expect(response).to have_http_status(:ok)
    end

    context 'with images' do
      let!(:category_with_image) { Spree::Category.create!(store: store, name: 'Hats', image: attachable_fixture('thinking-cat.jpg'), channels: [store.default_channel]) }

      it 'returns image URLs' do
        get :index

        category_data = json_response['data'].find { |t| t['id'] == category_with_image.prefixed_id }
        expect(category_data['image_url']).to be_present
      end
    end

    context 'filtering' do
      it 'filters by depth' do
        get :index, params: { q: { depth_eq: grandchild_category.depth } }

        ids = json_response['data'].pluck('id')
        expect(ids).to include(grandchild_category.prefixed_id)
      end

      it 'filters by parent_id' do
        get :index, params: { q: { parent_id_eq: child_category.id } }

        ids = json_response['data'].pluck('id')
        expect(ids).to include(grandchild_category.prefixed_id)
      end
    end

    context 'sorting' do
      let!(:taxon_b) { Spree::Category.create!(name: 'Bags', channels: [store.default_channel]) }
      let!(:taxon_z) { Spree::Category.create!(name: 'Zippers', channels: [store.default_channel]) }

      it 'sorts by name ascending' do
        get :index, params: { sort: 'name' }

        expect(response).to have_http_status(:ok)
        names = json_response['data'].map { |t| t['name'] }
        bags_index = names.index('Bags')
        zippers_index = names.index('Zippers')
        expect(bags_index).to be < zippers_index
      end

      it 'sorts by name descending' do
        get :index, params: { sort: '-name' }

        expect(response).to have_http_status(:ok)
        names = json_response['data'].map { |t| t['name'] }
        bags_index = names.index('Bags')
        zippers_index = names.index('Zippers')
        expect(zippers_index).to be < bags_index
      end

      context 'after a category is moved in the tree' do
        let(:root_ids) { [category, taxon_b, taxon_z].map(&:prefixed_id) }

        # What the admin reposition endpoint does to put a category first.
        before { taxon_z.move_to_left_of(category) }

        def listed_roots(params = {})
          get :index, params: params.merge(q: { depth_eq: 0 }, limit: 100)
          json_response['data'].select { |data| root_ids.include?(data['id']) }
        end

        it 'lists categories in tree order with their position among siblings', :aggregate_failures do
          roots = listed_roots

          expect(roots.pluck('name')).to eq(['Zippers', 'Category 1', 'Bags'])
          expect(roots.pluck('position')).to eq([0, 1, 2])
        end

        it 'sorts by position in tree order' do
          expect(listed_roots(sort: 'position').pluck('name')).to eq(['Zippers', 'Category 1', 'Bags'])
          expect(listed_roots(sort: '-position').pluck('name')).to eq(['Bags', 'Category 1', 'Zippers'])
        end

        it 'lets an explicit sort override tree order' do
          expect(listed_roots(sort: 'name').pluck('name')).to eq(['Bags', 'Category 1', 'Zippers'])
        end

        it 'numbers expanded children among their siblings' do
          second_child = Spree::Category.create!(name: 'Category 5', parent: category, channels: [store.default_channel])
          second_child.move_to_left_of(child_category)

          get :show, params: { id: category.prefixed_id, expand: 'children' }

          expect(json_response['children'].map { |child| [child['name'], child['position']] }).to eq([['Category 5', 0], ['Category 2', 1]])
        end
      end

      # `sort[]=-name` and `page[]=2` arrive as an Array, `limit[a]=1` as a Hash.
      it 'ignores sort, page and limit sent as an array or a hash' do
        get :index, params: { sort: ['-name'], page: ['2'], limit: { a: '1' } }

        expect(response).to have_http_status(:ok)
        expect(json_response['meta']).to include('page' => 1, 'limit' => 25)

        get :index, params: { sort: { a: '-name' } }

        expect(response).to have_http_status(:ok)
      end
    end

    context 'without API key' do
      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'returns unauthorized' do
        get :index

        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'GET #show' do
    context 'finding by permalink' do
      it 'returns the category by permalink', :aggregate_failures do
        get :show, params: { id: category.permalink }

        expect(response).to have_http_status(:ok)
        expect(json_response).to include('id', 'name', 'permalink')
        expect(json_response['id']).to eq(category.prefixed_id)
        expect(json_response['name']).to eq(category.name)
        expect(json_response['permalink']).to eq(category.permalink)
      end

      it 'returns a nested category, with its parent, by full permalink path', :aggregate_failures do
        get :show, params: { id: child_category.permalink }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(child_category.prefixed_id)
        expect(json_response['name']).to eq(child_category.name)
        expect(json_response['parent_id']).to eq(category.prefixed_id)
      end
    end

    context 'after a rename' do
      let!(:renamed) { Spree::Category.create!(name: 'Shoes', permalink: 'shoes', channels: [store.default_channel]) }

      before { renamed.update!(permalink: 'footwear') }

      it 'resolves the old permalink and returns the current one' do
        get :show, params: { id: 'shoes' }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(renamed.prefixed_id)
        expect(json_response['permalink']).to eq(renamed.reload.permalink)
      end

      it "does not resolve another store's old permalink" do
        foreign = Spree::Category.create!(store: other_store, name: 'Hats', permalink: 'hats', channels: [other_store.default_channel])
        foreign.update!(permalink: 'caps')

        get :show, params: { id: 'hats' }

        expect(response).to have_http_status(:not_found)
      end

      it 'returns not found for an old permalink of a category unpublished from the channel' do
        pos = Spree::Channel.create!(store: store, code: 'pos', name: 'POS')
        renamed.update!(publications: [{ channel_id: pos.prefixed_id }])

        get :show, params: { id: 'shoes' }

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'finding by prefix_id' do
      it 'returns the category by prefix_id' do
        get :show, params: { id: category.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(category.prefixed_id)
        expect(json_response['name']).to eq(category.name)
        expect(json_response['permalink']).to eq(category.permalink)
      end
    end

    it 'does not include lft and rgt in store API' do
      get :show, params: { id: category.prefixed_id }

      expect(json_response).not_to include('lft', 'rgt')
    end

    context 'with expand=ancestors' do
      it 'returns ancestors for breadcrumbs' do
        get :show, params: { id: grandchild_category.prefixed_id, expand: 'ancestors' }

        expect(response).to have_http_status(:ok)
        expect(json_response['ancestors']).to be_an(Array)
        ancestor_ids = json_response['ancestors'].pluck('id')
        expect(ancestor_ids).to include(category.prefixed_id, child_category.prefixed_id)
      end

      it 'returns empty ancestors for a top-level category' do
        get :show, params: { id: category.prefixed_id, expand: 'ancestors' }

        expect(response).to have_http_status(:ok)
        expect(json_response['ancestors']).to eq([])
      end
    end

    context 'with expand=children' do
      it 'returns children' do
        get :show, params: { id: category.prefixed_id, expand: 'children' }

        expect(response).to have_http_status(:ok)
        expect(json_response['children']).to be_an(Array)
        expect(json_response['children'].pluck('id')).to include(child_category.prefixed_id)
      end
    end

    context 'with translations', if: Spree::Category.include?(Spree::TranslatableResource) do
      let!(:translated_taxon) do
        Spree::Category.create!(name: 'Clothing', permalink: 'clothing', channels: [store.default_channel]).tap do |t|
          Mobility.with_locale(:fr) do
            t.name = 'Vêtements'
            t.permalink = 'vetements'
            t.save!
          end
        end
      end

      before do
        allow(store).to receive(:supported_locales_list).and_return(%w[en fr])
        allow(store).to receive(:default_locale).and_return('en')
      end

      it 'finds category by English permalink with English locale' do
        request.headers['x-spree-locale'] = 'en'
        get :show, params: { id: translated_taxon.permalink }

        expect(response).to have_http_status(:ok)
        expect(json_response['name']).to eq('Clothing')
        expect(json_response['permalink']).to eq(translated_taxon.permalink)
      end

      it 'finds category by French permalink with French locale' do
        french_permalink = Mobility.with_locale(:fr) { translated_taxon.permalink }
        request.headers['x-spree-locale'] = 'fr'
        get :show, params: { id: french_permalink }

        expect(response).to have_http_status(:ok)
        expect(json_response['name']).to eq('Vêtements')
        expect(json_response['permalink']).to eq(french_permalink)
      end

      it 'returns translated content based on locale header' do
        request.headers['x-spree-locale'] = 'fr'
        get :show, params: { id: translated_taxon.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(json_response['name']).to eq('Vêtements')
      end

      it 'resolves an old French permalink and returns the current one' do
        Mobility.with_locale(:fr) { translated_taxon.update!(permalink: 'habits') }
        request.headers['x-spree-locale'] = 'fr'

        get :show, params: { id: 'vetements' }

        expect(response).to have_http_status(:ok)
        expect(json_response['id']).to eq(translated_taxon.prefixed_id)
        expect(json_response['permalink']).to eq('habits')
      end

      it 'returns 404 when searching French permalink with English locale' do
        request.headers['x-spree-locale'] = 'en'
        get :show, params: { id: 'vetements' }

        expect(response).to have_http_status(:not_found)
      end

      context 'locale fallback' do
        let!(:english_only_taxon) do
          Spree::Category.create!(name: 'Electronics', channels: [store.default_channel])
        end

        it 'falls back to default locale when category has no translation in requested locale' do
          request.headers['x-spree-locale'] = 'fr'
          get :show, params: { id: english_only_taxon.permalink }

          expect(response).to have_http_status(:ok)
          expect(json_response['id']).to eq(english_only_taxon.prefixed_id)
          expect(json_response['name']).to eq('Electronics')
        end

        it 'returns translated content when translation exists' do
          request.headers['x-spree-locale'] = 'fr'
          get :show, params: { id: translated_taxon.permalink }

          expect(response).to have_http_status(:ok)
          expect(json_response['id']).to eq(translated_taxon.prefixed_id)
          expect(json_response['name']).to eq('Vêtements')
        end
      end
    end

    context 'error handling' do
      it 'returns not found for non-existent category' do
        get :show, params: { id: 'non-existent-permalink' }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
        expect(json_response['error']['message']).to be_present
      end

      it 'returns not found for category from another store' do
        get :show, params: { id: other_store_category.permalink }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
      end

      it 'returns not found for invalid prefix_id' do
        get :show, params: { id: 'ctg_invalid123' }

        expect(response).to have_http_status(:not_found)
        expect(json_response['error']['code']).to eq('record_not_found')
      end
    end

    context 'without API key' do
      before { request.headers['X-Spree-Api-Key'] = nil }

      it 'returns unauthorized' do
        get :show, params: { id: category.permalink }

        expect(response).to have_http_status(:unauthorized)
        expect(json_response['error']['code']).to eq('invalid_token')
        expect(json_response['error']['message']).to be_present
      end
    end
  end

  describe 'channel publishing' do
    let(:pos) { Spree::Channel.create!(store: store, code: 'pos', name: 'POS') }

    before { child_category.update!(publications: [{ channel_id: pos.prefixed_id }]) }

    it 'leaves out a category unpublished from the channel and its subtree' do
      get :index

      expect(json_response['data'].pluck('id')).to include(category.prefixed_id)
      expect(json_response['data'].pluck('id')).not_to include(child_category.prefixed_id, grandchild_category.prefixed_id)
    end

    it 'answers not found for an unpublished category and its subcategories' do
      get :show, params: { id: child_category.permalink }
      expect(response).to have_http_status(:not_found)

      get :show, params: { id: grandchild_category.prefixed_id }
      expect(response).to have_http_status(:not_found)
    end

    it 'leaves unpublished children out of an expanded category' do
      get :show, params: { id: category.prefixed_id, expand: 'children' }

      expect(json_response['children']).to be_empty
    end
  end

  describe 'locale and currency headers' do
    context 'x-spree-locale header' do
      before do
        allow(store).to receive(:supported_locales_list).and_return(%w[en fr])
        allow(store).to receive(:default_locale).and_return('en')
      end

      it 'sets locale from header' do
        request.headers['x-spree-locale'] = 'fr'
        get :show, params: { id: category.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(I18n.locale).to eq(:fr)
      end

      it 'falls back to default locale for unsupported locale' do
        request.headers['x-spree-locale'] = 'de'
        get :show, params: { id: category.prefixed_id }

        expect(response).to have_http_status(:ok)
        expect(I18n.locale).to eq(:en)
      end
    end

    context 'x-spree-currency header' do
      before do
        allow(store).to receive(:supported_currencies_list).and_return([Money::Currency.find('USD'), Money::Currency.find('EUR')])
        allow(store).to receive(:default_currency).and_return('USD')
      end

      it 'sets currency from header' do
        request.headers['x-spree-currency'] = 'EUR'
        get :show, params: { id: category.permalink }

        expect(response).to have_http_status(:ok)
        expect(controller.send(:current_currency)).to eq('EUR')
      end

      it 'falls back to default currency for unsupported currency' do
        request.headers['x-spree-currency'] = 'GBP'
        get :show, params: { id: category.permalink }

        expect(response).to have_http_status(:ok)
        expect(controller.send(:current_currency)).to eq('USD')
      end
    end
  end
end
