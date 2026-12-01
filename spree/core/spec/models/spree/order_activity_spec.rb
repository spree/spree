require 'spec_helper'

RSpec.describe Spree::OrderActivity, type: :model do
  let(:order) { create(:completed_order_with_totals) }

  describe 'editing' do
    it 'lets a comment be rewritten within the window and marks it edited' do
      comment = create(:order_activity, order: order)

      travel 4.minutes do
        expect(comment.update(body: 'Hold until Tuesday')).to be(true)
        expect(comment.edited_at).to be_present
      end
    end

    it 'refuses a comment once the window has passed' do
      comment = create(:order_activity, order: order)

      travel 6.minutes do
        expect(comment.update(body: 'Too late')).to be(false)
        expect(comment.errors[:base]).to include(I18n.t('spree.order_activity_edit_window_passed', minutes: 5))
      end
    end

    it 'refuses any entry that is not a comment' do
      entry = create(:order_activity, order: order, kind: 'order.placed', category: 'order', body: nil)

      expect(entry.update(body: 'Rewritten')).to be(false)
      expect(entry.errors[:base]).to include(I18n.t('spree.order_activity_not_editable'))
    end

    it 'gives only a comment an edit deadline' do
      comment = create(:order_activity, order: order)
      entry = create(:order_activity, order: order, kind: 'order.placed', category: 'order', body: nil)

      expect(comment.editable_until).to eq(comment.created_at + 5.minutes)
      expect(entry.editable_until).to be_nil
    end
  end
end
