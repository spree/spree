require 'yaml'

module Spree
  # The jobs a Spree application runs on a schedule (lib/spree/recurring_jobs.yml),
  # and the work of keeping an application's own schedule complete.
  #
  # A release can add a scheduled job. The class arrives with the gem, but
  # the schedule lives in the application's config/recurring.yml, which no
  # gem update touches. `spree:install:recurring_jobs`, a step of
  # `spree:upgrade`, adds the entries that file lacks, the way
  # `spree:install:migrations` copies the migrations it lacks.
  module RecurringJobs
    ENVIRONMENT = 'production'.freeze
    WIDTH = 78
    # Where other schedulers keep theirs: sidekiq-cron, sidekiq-scheduler, whenever.
    OTHER_SCHEDULES = %w[schedule.yml sidekiq.yml schedule.rb].freeze
    # What a Solid Queue task is described by. ERB may write these values;
    # anything else it writes could be a task this cannot see.
    TASK_ATTRIBUTES = %w[class command schedule args queue_name priority description].freeze

    # Raised when adding the jobs as text would change a task the schedule already runs.
    class UnsupportedSchedule < StandardError; end

    class << self
      # @return [Array<Hash>] every scheduled job, keyed by symbol
      def list
        @list ||= YAML.safe_load_file(File.expand_path('recurring_jobs.yml', __dir__)).map(&:symbolize_keys).freeze
      end

      # What a schedule has to mention for a job to count as scheduled: the
      # job class, or for a command the text that names what it runs.
      #
      # @param job [Hash]
      # @return [String]
      def signature(job)
        job[:class] || job[:mentions]
      end

      # The jobs a text does not mention. A job left in a schedule as a
      # comment counts as mentioned, so commenting one out keeps it out.
      #
      # @param text [String]
      # @return [Array<Hash>]
      def missing_from(text)
        list.reject { |job| text.include?(signature(job)) }
      end

      # The jobs a config/recurring.yml does not schedule in production,
      # read the way Solid Queue reads it: the tasks of the production
      # section with its aliases resolved, or of a file that has no sections.
      # A job another environment's section runs is still missing. A job
      # named in a comment of that section counts as scheduled, which is how
      # an operator keeps one out.
      #
      # @param schedule [String] the text of the file
      # @return [Array<Hash>]
      def unscheduled_in(schedule)
        # Solid Queue runs an entry only when it has a schedule.
        tasks = production_tasks(schedule).values.select { |task| task.is_a?(Hash) && task.key?('schedule') }
        comments = production_comments(schedule)

        list.reject { |job| tasks.any? { |task| runs?(task, job) } || comments.include?(signature(job)) }
      end

      # What an application's schedule lacks, and whether config/recurring.yml
      # is the file to complete. An application with another scheduler's file
      # schedules there: that file is read for mentions and never written,
      # and a config/recurring.yml left beside it is not what runs.
      #
      # @param config_dir [Pathname] the application's config directory
      # @return [Hash] `:missing` jobs; `:path` of config/recurring.yml when
      #   it is the schedule to complete, else nil; `:checked`, whether there
      #   was any schedule to read
      def survey(config_dir)
        path = config_dir.join('recurring.yml')
        others = OTHER_SCHEDULES.map { |name| config_dir.join(name) }.select(&:exist?)
        return { missing: missing_from(others.map(&:read).join("\n")), path: nil, checked: true } if others.any?

        {
          missing: path.exist? ? unscheduled_in(path.read) : list,
          path: (path if path.exist? || defined?(::SolidQueue).present?),
          checked: path.exist?
        }
      end

      # Adds the jobs the file lacks to its production section, keeping the
      # rest of the file as it is, comments included. Creates the file when
      # there is none. Writes nothing when the result would not parse, would
      # change a task production already runs, or when ERB names the tasks.
      #
      # @param path [String, Pathname] the application's config/recurring.yml
      # @return [Array<Hash>] the jobs added
      # @raise [Psych::SyntaxError] when the file, with the jobs added, is not valid YAML
      # @raise [UnsupportedSchedule] when the file's production section is not one text can be added to
      def install(path)
        schedule = File.exist?(path) ? File.read(path) : ''
        missing = unscheduled_in(schedule)
        return [] if missing.empty?

        if renders_tasks?(schedule)
          raise UnsupportedSchedule, "#{path} writes tasks through ERB, which is not run here, so an added job could repeat one of them. " \
                                     "Add them by hand: #{missing.map { |job| signature(job) }.to_sentence}."
        end

        completed = add_to(schedule, missing)
        changed = (production_tasks(schedule).to_a - production_tasks(parse(completed)).to_a).map(&:first)
        if changed.any?
          raise UnsupportedSchedule, "Adding the jobs to #{path} would change #{changed.to_sentence}. " \
                                     "Add them by hand: #{missing.map { |job| signature(job) }.to_sentence}."
        end

        File.write(path, completed)
        missing
      end

      # @param schedule [String]
      # @param jobs [Array<Hash>]
      # @return [String] the schedule with the jobs at the end of its production section
      def add_to(schedule, jobs)
        lines = schedule.lines
        existing = production_tasks(schedule)
        entries = jobs.map { |job| entry(job, existing.keys) }.join("\n")
        section = section_start(lines)
        # Solid Queue reads a file with no section for the environment as one list of tasks.
        flat = section.nil? && existing.any? && !schedule.match?(/^["']?#{ENVIRONMENT}["']?\s*:/)
        return "#{schedule.rstrip}\n\n#{entries.gsub(/^  /, '')}" if flat
        return "#{schedule.rstrip}\n\n#{ENVIRONMENT}:\n#{entries}".lstrip if section.nil?

        stop = section_end(lines, section)
        before = lines[0...stop].join.rstrip
        after = lines[stop..].join.sub(/\A\n+/, '')
        separator = stop == section + 1 ? "\n" : "\n\n"
        "#{before}#{separator}#{entries}#{"\n#{after}" unless after.empty?}"
      end

      private

      # The line after the section's last task. Blank lines and unindented
      # comments above the next top-level key belong to that key.
      def section_end(lines, section)
        stop = next_key(lines, section)
        stop -= 1 while stop > section + 1 && (lines[stop - 1].strip.empty? || lines[stop - 1].start_with?('#'))
        stop
      end

      def section_start(lines)
        lines.index { |line| line.match?(/\A#{ENVIRONMENT}:\s*(&\S+\s*)?(#.*)?$/) }
      end

      # The line of the top-level key after the section, or the end of the file.
      def next_key(lines, section)
        ((section + 1)...lines.size).find { |index| lines[index].match?(/\A[^\s#]/) } || lines.size
      end

      # Whether ERB may write a task's name or whole tasks: an output tag
      # anywhere but in the value of a task's own attribute.
      def renders_tasks?(schedule)
        schedule.each_line.any? do |line|
          tag = line.index('<%=')
          next false if tag.nil?

          colon = line.index(':')
          !(colon && colon < tag && TASK_ATTRIBUTES.include?(line[0...colon].strip))
        end
      end

      def runs?(task, job)
        job[:class] ? task['class'] == job[:class] : task['command'].to_s.include?(job[:mentions])
      end

      # Solid Queue renders the file as ERB before reading it. The tags are
      # taken out rather than run: completing a schedule must not execute it.
      def parse(schedule)
        head, *tagged = schedule.split('<%', -1)
        text = head.to_s + tagged.map { |chunk| chunk.partition('%>').last }.join

        YAML.safe_load(text, aliases: true, permitted_classes: [Symbol, Date, Time])
      end

      # The comments that can keep a job out of production: those of its
      # section, or of the whole file when it lists tasks without sections.
      def production_comments(schedule)
        lines = schedule.lines
        # Looser than where jobs are added: `production: *tasks` is a section too.
        section = lines.index { |line| line.start_with?("#{ENVIRONMENT}:") }
        sectionless = section.nil? && (schedule.strip.empty? || production_tasks(schedule).any?)
        scope = if section then lines[section...next_key(lines, section)]
                elsif sectionless then lines
                else []
                end

        scope.select { |line| line.lstrip.start_with?('#') }.join
      end

      # The tasks production runs, the way Solid Queue reads them: the
      # production section, or the tasks at the top of a file that has none.
      def production_tasks(schedule)
        parsed = schedule.is_a?(String) ? parse(schedule) : schedule
        return {} unless parsed.is_a?(Hash)

        tasks = parsed.key?(ENVIRONMENT) ? parsed[ENVIRONMENT] : parsed.select { |_key, task| task.is_a?(Hash) && task.key?('schedule') }
        tasks.is_a?(Hash) ? tasks : {}
      rescue Psych::Exception
        {}
      end

      def entry(job, taken)
        key = taken.include?(job[:key]) ? "spree_#{job[:key]}" : job[:key]
        run = job[:class] ? "class: #{job[:class]}" : "command: #{job[:command].to_json}"

        "#{[*comment(job[:description]), "  #{key}:", "    #{run}", "    schedule: #{job[:schedule]}"].join("\n")}\n"
      end

      def comment(description)
        description.split.each_with_object([+'  #']) do |word, wrapped|
          wrapped << +'  #' if wrapped.last.length + word.length + 1 > WIDTH
          wrapped.last << " #{word}"
        end
      end
    end
  end
end
