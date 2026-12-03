namespace :spree do
  namespace :brands do
    desc <<~DESC
      Records each brand's current slug in its slug history (6.1). A brand from
      an application's own table, adopted by the 6.1 migration, has no history,
      so after its first slug change the old slug would no longer find it.
      Idempotent: a brand whose slug is already in its history is skipped.
    DESC
    task backfill_slug_history: :environment do
      recorded = 0

      Spree::Brand.where.not(slug: [nil, '']).find_each do |brand|
        next if brand.slugs.exists?(slug: brand.slug)

        brand.slugs.create!(slug: brand.slug)
        recorded += 1
      end

      puts "  Recorded the slug of #{recorded} brand(s)"
    end
  end
end
