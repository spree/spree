namespace :spree do
  namespace :install do
    desc <<~DESC
      Completes config/recurring.yml with the scheduled jobs Spree needs. A
      release can add a job that must run on a schedule; this is how an
      existing application gets its entry, and it is a step of `spree:upgrade`.

      In development it adds the entries the file lacks. Anywhere else it only
      checks, and fails naming what is missing: a deployed file is not the one
      to edit. An application on another scheduler (config/schedule.yml,
      config/sidekiq.yml, config/schedule.rb) is checked there and never
      written to. A job a schedule mentions, even in a comment, counts as
      scheduled. DRY_RUN=1 lists what is missing and changes nothing.
    DESC
    task recurring_jobs: :environment do
      survey = Spree::RecurringJobs.survey(Rails.root.join('config'))
      missing = survey[:missing]
      list = ->(jobs, timing) { jobs.each { |job| puts "    #{Spree::RecurringJobs.signature(job)} (#{job[timing]})" } }
      guide = 'https://spreecommerce.org/docs/developer/deployment/background_jobs#recurring-jobs'

      if missing.empty?
        puts '  The schedule runs every Spree job.'
      elsif ENV['DRY_RUN'].present?
        puts "  The schedule lacks #{missing.size} job(s):"
        list.call(missing, survey[:path] ? :schedule : :cron)
      elsif Rails.env.local? && survey[:path]
        added = Spree::RecurringJobs.install(survey[:path])
        puts "  Added #{added.size} scheduled job(s) to config/recurring.yml:"
        list.call(added, :schedule)
        puts '  Review the file and commit it.'
      elsif survey[:path].nil? && (Rails.env.local? || !survey[:checked])
        # Another scheduler, in a form this cannot write, or in no file it can read.
        puts "  Add these jobs to the scheduler this application uses, then run this again. See #{guide}"
        list.call(missing, :cron)
      else
        puts "  The schedule lacks #{missing.size} job(s):"
        list.call(missing, survey[:path] ? :schedule : :cron)
        fix = survey[:path] ? 'Run `bin/rails spree:install:recurring_jobs` in development, commit config/recurring.yml' : 'Add them to its schedule'
        abort "This application does not schedule #{missing.pluck(:key).to_sentence}. #{fix} and deploy."
      end
    end
  end
end
