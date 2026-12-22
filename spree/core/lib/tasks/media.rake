namespace :spree do
  namespace :media do
    desc 'Backfill primary_media_id for all variants and products'
    task backfill_primary_media: :environment do
      puts 'Backfilling variant primary_media...'
      Spree::Variant.where(primary_media_id: nil).where.not(media_count: 0).find_each do |variant|
        first_media = variant.gallery_media.first
        variant.update_column(:primary_media_id, first_media.id) if first_media
      end

      puts 'Backfilling product primary_media...'
      Spree::Product.where(primary_media_id: nil).where.not(media_count: 0).find_each do |product|
        first_media = product.gallery_media.first
        product.update_column(:primary_media_id, first_media.id) if first_media
      end

      puts 'Done!'
    end

    # Runs Spree::Images::MigrateProductMediaJob inline for every product that
    # still has at least one variant-pinned asset. Inline, because the next
    # upgrade step deletes master variants and with them any image not yet
    # moved. The job is idempotent, so re-running this task is safe.
    #
    # ENV vars:
    #   BATCH_SIZE — products fetched per scope batch (default: 500)
    desc 'Migrate legacy variant-pinned images to product-level media'
    task migrate_master_images_to_product_media: :environment do
      batch_size = ENV.fetch('BATCH_SIZE', 500).to_i
      batch_size = 500 if batch_size < 1

      # Subquery (not pluck) so the product set doesn't materialize in Ruby —
      # important for catalogs with millions of products.
      variant_product_ids = Spree::Variant
                              .joins("INNER JOIN #{Spree::Media.table_name} ON " \
                                     "#{Spree::Media.table_name}.viewable_id = #{Spree::Variant.table_name}.id " \
                                     "AND #{Spree::Media.table_name}.viewable_type = 'Spree::Variant'")
                              .select(:product_id)

      migrated = 0
      failed = {}
      # with_deleted: remove_master_variant deletes the masters of soft-deleted
      # products too.
      Spree::Product.with_deleted.where(id: variant_product_ids).find_each(batch_size: batch_size) do |product|
        # `perform` rather than `perform_now`, whose retry handling would
        # swallow an error and report the product as moved.
        Spree::Images::MigrateProductMediaJob.new.perform(product.id)
        migrated += 1
      rescue StandardError => e
        Rails.error.report(e, source: 'spree.media', context: { product_id: product.id })
        failed[product.id] = "#{e.class}: #{e.message}"
      end

      puts "Moved the variant-pinned images of #{migrated} products to product-level media."
      next if failed.empty?

      failed.each { |product_id, error| puts "  product #{product_id}: #{error}" }
      abort "The images of #{failed.size} products could not be moved. Fix the errors above and run this again."
    end
  end
end
