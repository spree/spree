namespace :spree do
  namespace :digital_links do
    desc <<~DESC
      Stores the expiry of every digital link issued before 6.1, as computed
      from when it was issued and the asset's or store's day limit. Links of
      stores that do not limit days stay without one: they never expire.
      Idempotent: links that already have an expiry are skipped.
    DESC
    task backfill_expiry: :environment do
      count = Spree::DigitalLink.backfill_expires_at(batch_size: (ENV['BATCH_SIZE'] || 1_000).to_i)
      puts "  Stored the expiry of #{count} digital link(s)"
    end
  end
end
