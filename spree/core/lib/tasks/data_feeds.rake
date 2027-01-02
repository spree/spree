namespace :spree do
  namespace :data_feeds do
    desc <<~DESC
      Queues a generation of every active product feed (6.2). Feeds are no
      longer built per request, so run it once after upgrading, or the old
      feed URL answers 404 until a product changes or the four-hourly job runs.
      Idempotent: generating a feed again rewrites its files.
    DESC
    task generate: :environment do
      Spree::DataFeeds::RegenerateAllJob.perform_now
      puts "  Queued #{Spree::DataFeed.active.count} feed(s)"
    end
  end
end
