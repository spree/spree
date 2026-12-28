namespace :spree do
  desc <<~DESC
    Migrates products off the master variant. Idempotent (products that already
    have a default_variant_id are skipped) and loud about deletions.

    For each product:
      * With real variants: point default_variant_id at the first variant by
        position, then delete the now-empty master — unless it still carries
        line items, in which case keep it as a discontinued regular variant
        (is_master=false) so historical orders stay intact without exposing it
        as a sellable variant.
      * Simple (no-variant) products: convert the master into a regular variant
        (is_master=false) and point default_variant_id at it.
      * Recompute variant_count to the real variant count.

    Images still pinned to a master are moved to the product first, as
    +spree:media:migrate_master_images_to_product_media+ does. A master the
    move could not empty is kept as a discontinued variant, so no image is
    deleted with it.
  DESC
  task remove_master_variant: :environment do
    migrated = converted = deleted = kept = 0
    pinned_media = ->(variant) { Spree::Media.where(viewable_type: 'Spree::Variant', viewable_id: variant.id) }

    # with_deleted: Product/Variant are paranoid, so soft-deleted rows would
    # otherwise be skipped and keep a NULL default_variant_id.
    Spree::Product.with_deleted.where(default_variant_id: nil).find_each do |product|
      master = Spree::Variant.where(product_id: product.id, is_master: true).first
      first_variant = Spree::Variant.where(product_id: product.id, is_master: false).order(:position).first

      # Before default_variant_id is set, so every image keeps its link to the
      # variant that had it. `perform` rather than `perform_now`, whose retry
      # handling would swallow a transient error and let the delete below
      # take the images.
      Spree::Images::MigrateProductMediaJob.new.perform(product.id) if master && pinned_media.call(master).exists?

      if first_variant
        product.update_column(:default_variant_id, first_variant.id)

        if master && (master.line_items.exists? || pinned_media.call(master).exists?)
          # Keep for order history or for images left on it, but discontinue so
          # the demoted master isn't exposed as a live, sellable variant.
          master.update_columns(is_master: false, discontinue_on: master.discontinue_on || Time.current)
          kept += 1
        elsif master
          Rails.logger.info("[remove_master_variant] deleting master variant #{master.id} of product #{product.id}")
          master.really_destroy!
          deleted += 1
        end
      elsif master
        master.update_column(:is_master, false)
        product.update_column(:default_variant_id, master.id)
        converted += 1
      else
        next
      end

      variant_count = Spree::Variant.where(product_id: product.id, deleted_at: nil).count
      product.update_column(:variant_count, variant_count)

      migrated += 1
    end

    puts "  Migrated #{migrated} product(s): converted #{converted} simple master(s), " \
         "deleted #{deleted} ghost master(s), kept #{kept} discontinued master(s) with order history or images."
  end
end
