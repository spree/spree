require 'spec_helper'
require 'tmpdir'

RSpec.describe Spree::RecurringJobs do
  let(:announce) { described_class.list.find { |job| job[:key] == 'announce_publications' } }
  let(:prune) { described_class.list.find { |job| job[:key] == 'prune_price_history' } }

  describe '.list' do
    it 'names a job class that exists, or a command, and a schedule for every job' do
      described_class.list.each do |job|
        expect(job[:class].present? ^ job[:command].present?).to be(true), "#{job[:key]} needs a class or a command"
        expect(job[:class].constantize).to be < ActiveJob::Base if job[:class]
        expect(job.values_at(:schedule, :cron, :description)).to all(be_present)
        expect(described_class.signature(job)).to be_present
      end
    end

    it 'is what the background jobs guide describes' do
      guide = File.expand_path('../../../../../docs/developer/deployment/background_jobs.mdx', __dir__)
      skip 'docs are not checked out' unless File.exist?(guide)

      undocumented = described_class.missing_from(File.read(guide))

      expect(undocumented.pluck(:key)).to be_empty
    end
  end

  describe '.missing_from' do
    it 'lists the jobs a text does not mention' do
      schedule = described_class.add_to('', described_class.list - [announce, prune])

      expect(described_class.missing_from(schedule)).to contain_exactly(announce, prune)
    end
  end

  describe '.unscheduled_in' do
    let(:entry) { "  announce_publications:\n    class: Spree::Publications::AnnounceJob\n    schedule: every 5 minutes\n" }
    let(:ping) { "  ping:\n    class: PingJob\n    schedule: every hour\n" }

    it 'reads the tasks of the production section' do
      expect(described_class.unscheduled_in("production:\n#{entry}")).not_to include(announce)
      expect(described_class.unscheduled_in("production:\n#{ping}")).to include(announce)
    end

    it 'does not take a job another environment runs as scheduled in production' do
      expect(described_class.unscheduled_in("production:\n#{ping}\nstaging:\n#{entry}")).to include(announce)
      expect(described_class.unscheduled_in("development:\n#{entry}")).to include(announce)
    end

    it 'follows the aliases production borrows its tasks through, and no further' do
      borrowed = "default: &default\n#{entry}\nproduction:\n  <<: *default\n"
      elsewhere = "default: &default\n#{ping}\nproduction:\n  <<: *default\n\nstaging:\n#{entry}"

      expect(described_class.unscheduled_in(borrowed)).not_to include(announce)
      expect(described_class.unscheduled_in(elsewhere)).to include(announce)
    end

    it 'reads a file with no sections as one list of tasks' do
      expect(described_class.unscheduled_in(entry.gsub(/^  /, ''))).not_to include(announce)
    end

    it 'takes a job left as a comment in the production section as scheduled, so commenting one out keeps it out' do
      commented = "  # announce_publications:\n  #   class: Spree::Publications::AnnounceJob\n"

      expect(described_class.unscheduled_in("production:\n#{ping}#{commented}")).not_to include(announce)
      expect(described_class.unscheduled_in("production:\n#{ping}\nstaging:\n#{commented}#{ping}")).to include(announce)
      expect(described_class.unscheduled_in("default: &tasks\n#{ping}\nproduction: *tasks\n\nstaging:\n#{commented}")).to include(announce)
      expect(described_class.unscheduled_in("\"production\":\n#{commented}")).not_to include(announce)
    end

    it 'does not count an entry with no schedule, which Solid Queue never runs' do
      unscheduled = "production:\n  announce_publications:\n    class: Spree::Publications::AnnounceJob\n"

      expect(described_class.unscheduled_in(unscheduled)).to include(announce)
    end

    it 'finds a command by what it runs' do
      expect(described_class.unscheduled_in(described_class.add_to('', [prune]))).not_to include(prune)
    end
  end

  describe '.survey' do
    around { |example| Dir.mktmpdir { |dir| @config = Pathname.new(dir) and example.run } }

    let(:complete) { described_class.add_to('', described_class.list) }

    it 'names config/recurring.yml as the schedule to complete when it is the only one' do
      @config.join('recurring.yml').write(described_class.add_to('', described_class.list - [announce]))

      expect(described_class.survey(@config)).to eq(missing: [announce], path: @config.join('recurring.yml'), checked: true)
    end

    it 'reads another scheduler\'s file for the jobs and never offers a file to write' do
      # A config/recurring.yml left beside it is not what runs, however complete.
      @config.join('recurring.yml').write(complete)
      @config.join('schedule.yml').write(complete.sub('Spree::Publications::AnnounceJob', 'OtherJob'))

      expect(described_class.survey(@config)).to eq(missing: [announce], path: nil, checked: true)

      @config.join('schedule.yml').write(complete)
      expect(described_class.survey(@config)).to eq(missing: [], path: nil, checked: true)
    end

    it 'says so when there is no schedule to read' do
      hide_const('SolidQueue')

      expect(described_class.survey(@config)).to eq(missing: described_class.list, path: nil, checked: false)
    end
  end

  describe '.add_to' do
    def tasks(schedule, environment = 'production')
      YAML.safe_load(schedule, aliases: true).fetch(environment)
    end

    it 'adds the jobs at the end of the production section, with their comment' do
      schedule = "# Mine\nproduction:\n  nightly_report:\n    class: MyReportJob\n    schedule: at 5am every day\n"

      completed = described_class.add_to(schedule, [announce])

      expect(completed).to start_with(schedule)
      expect(completed).to include("\n\n  # Send the published / unpublished events")
      expect(tasks(completed)).to eq(
        'nightly_report' => { 'class' => 'MyReportJob', 'schedule' => 'at 5am every day' },
        'announce_publications' => { 'class' => 'Spree::Publications::AnnounceJob', 'schedule' => 'every 5 minutes' }
      )
    end

    it 'stays inside the production section when another section follows' do
      schedule = <<~YAML
        production:
          nightly_report:
            class: MyReportJob
            schedule: at 5am every day

        # Staging runs less.
        staging:
          nightly_report:
            class: MyReportJob
            schedule: at 6am every day
      YAML

      completed = described_class.add_to(schedule, [announce])

      expect(tasks(completed).keys).to eq(%w[nightly_report announce_publications])
      expect(tasks(completed, 'staging').keys).to eq(%w[nightly_report])
      expect(completed).to include("    schedule: every 5 minutes\n\n# Staging runs less.\nstaging:")
    end

    it 'starts a production section in a file that has none' do
      expect(tasks(described_class.add_to('', [announce])).keys).to eq(%w[announce_publications])
      expect(tasks(described_class.add_to("development:\n  ping:\n    class: PingJob\n    schedule: every hour\n", [announce])).keys).
        to eq(%w[announce_publications])
    end

    it 'adds to a production section that carries an anchor' do
      schedule = "production: &tasks\n  ping:\n    class: PingJob\n    schedule: every hour\nstaging: *tasks\n"

      expect(tasks(described_class.add_to(schedule, [announce])).keys).to eq(%w[ping announce_publications])
    end

    it 'adds to the top of a file that lists its tasks without environments' do
      schedule = "ping:\n  class: PingJob\n  schedule: every hour\n"

      expect(YAML.safe_load(described_class.add_to(schedule, [announce])).keys).to eq(%w[ping announce_publications])
    end

    it 'writes a command the way Solid Queue reads it' do
      expect(tasks(described_class.add_to('', [prune]))['prune_price_history']['command']).to eq(prune[:command])
    end

    it 'adds to a production section whose key is quoted' do
      completed = described_class.add_to("\"production\":\n  ping:\n    class: PingJob\n    schedule: every hour\n", [announce])

      expect(tasks(completed).keys).to eq(%w[ping announce_publications])
      expect(completed.scan('production').size).to eq(1)
    end

    it 'gives a job another name when the application already uses its key' do
      schedule = "production:\n  announce_publications:\n    class: MyAnnouncementsJob\n    schedule: every hour\n"

      expect(tasks(described_class.add_to(schedule, [announce])).keys).to eq(%w[announce_publications spree_announce_publications])
    end
  end

  describe '.install' do
    around { |example| Dir.mktmpdir { |dir| @path = File.join(dir, 'recurring.yml') and example.run } }

    it 'adds what the file lacks, once' do
      File.write(@path, described_class.add_to('', described_class.list - [announce]))

      expect(described_class.install(@path)).to eq([announce])
      expect(described_class.install(@path)).to be_empty
      expect(described_class.missing_from(File.read(@path))).to be_empty
    end

    it 'creates the file with every job when there is none' do
      expect(described_class.install(@path)).to eq(described_class.list)
      expect(YAML.safe_load_file(@path)['production'].size).to eq(described_class.list.size)
    end

    it 'refuses a schedule written with ERB, since any tag can write a task an added job repeats' do
      [
        "production:\n  \"<%= ENV.fetch('ANNOUNCE_KEY') %>\":\n    class: PingJob\n    schedule: every hour\n",
        "production: <%= MySchedule.tasks.to_json %>\n",
        "production:\n  ping:\n    class: PingJob\n    schedule: <%= MySchedule.rest_of_the_file %>\n",
        "production:\n<% _erbout << MySchedule.tasks %>\n  ping:\n    class: PingJob\n    schedule: every hour\n"
      ].each do |schedule|
        File.write(@path, schedule)

        expect { described_class.install(@path) }.to raise_error(described_class::UnsupportedSchedule, /written with ERB/)
        expect(File.read(@path)).to eq(schedule)
      end
    end

    it 'still reads what a schedule written with ERB runs, without running the ERB' do
      branched = "production:\n<% if raise('not run') %>\n#{described_class.add_to('', described_class.list).lines.drop(1).join}<% end %>\n"

      expect(described_class.unscheduled_in(branched)).to be_empty
    end

    it 'leaves a file it cannot extend into valid YAML as it was' do
      broken = "production:\n  nightly_report: [unclosed\n"
      File.write(@path, broken)

      expect { described_class.install(@path) }.to raise_error(Psych::SyntaxError)
      expect(File.read(@path)).to eq(broken)
    end

    it 'leaves a file whose production tasks it would replace as it was' do
      aliased = "default: &default\n  ping:\n    class: PingJob\n    schedule: every hour\nproduction: *default\n"
      File.write(@path, aliased)

      expect { described_class.install(@path) }.to raise_error(described_class::UnsupportedSchedule, /would change ping/)
      expect(File.read(@path)).to eq(aliased)
    end
  end
end
