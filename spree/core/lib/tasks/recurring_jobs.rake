namespace :spree do
  namespace :install do
    desc <<~DESC
      Completes config/recurring.yml with the scheduled jobs Spree needs. A
      release can add a job that must run on a schedule; this is how an
      existing application gets its entry, and it is a step of `spree:upgrade`.

      In development it adds the entries the file lacks. Anywhere else it only
      checks, and fails naming what is missing: a deployed file is not the one
      to edit. A job the file mentions, even in a comment, counts as scheduled.
      DRY_RUN=1 lists what is missing and changes nothing.
    DESC
    task recurring_jobs: :environment do
      path = Rails.root.join('config/recurring.yml')
      schedule = File.exist?(path) ? File.read(path) : ''
      missing = Spree::RecurringJobs.missing_from(schedule)
      list = ->(jobs, timing) { jobs.each { |job| puts "    #{Spree::RecurringJobs.signature(job)} (#{job[timing]})" } }

      if missing.empty?
        puts '  config/recurring.yml schedules every Spree job.'
      elsif !File.exist?(path) && Rails.application.config.active_job.queue_adapter.to_s != 'solid_queue'
        # Another scheduler (sidekiq-cron, whenever) keeps its schedule elsewhere, in a form this cannot read.
        puts '  This application has no config/recurring.yml. Make sure the scheduler it uses runs these jobs:'
        list.call(missing, :cron)
        puts '  See https://spreecommerce.org/docs/developer/deployment/background_jobs#recurring-jobs'
      elsif ENV['DRY_RUN'].present?
        puts "  config/recurring.yml lacks #{missing.size} scheduled job(s):"
        list.call(missing, :schedule)
      elsif Rails.env.local?
        added = Spree::RecurringJobs.install(path)
        puts "  Added #{added.size} scheduled job(s) to config/recurring.yml:"
        list.call(added, :schedule)
        puts '  Review the file and commit it.'
      else
        puts "  config/recurring.yml lacks #{missing.size} scheduled job(s):"
        list.call(missing, :schedule)
        abort "config/recurring.yml lacks #{missing.pluck(:key).to_sentence}. Run `bin/rails spree:install:recurring_jobs` " \
              'in development, commit the file and deploy.'
      end
    end
  end
end
