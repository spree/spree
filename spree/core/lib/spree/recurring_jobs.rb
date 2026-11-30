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

      # The jobs a schedule does not mention. A job left in the file as a
      # comment counts as mentioned, so commenting one out keeps it out.
      #
      # @param schedule [String] the text of a schedule file
      # @return [Array<Hash>]
      def missing_from(schedule)
        list.reject { |job| schedule.include?(signature(job)) }
      end

      # Adds the jobs the file lacks to its production section, keeping the
      # rest of the file as it is, comments included. Creates the file when
      # there is none. Writes nothing when the result would not parse.
      #
      # @param path [String, Pathname] the application's config/recurring.yml
      # @return [Array<Hash>] the jobs added
      # @raise [Psych::SyntaxError] when the file, with the jobs added, is not valid YAML
      def install(path)
        schedule = File.exist?(path) ? File.read(path) : ''
        missing = missing_from(schedule)
        return [] if missing.empty?

        completed = add_to(schedule, missing)
        YAML.safe_load(completed, aliases: true)
        File.write(path, completed)
        missing
      end

      # @param schedule [String]
      # @param jobs [Array<Hash>]
      # @return [String] the schedule with the jobs at the end of its production section
      def add_to(schedule, jobs)
        lines = schedule.lines
        taken = taken_keys(schedule)
        entries = jobs.map { |job| entry(job, taken) }.join("\n")
        section = lines.index { |line| line.match?(/\A#{ENVIRONMENT}:\s*(#.*)?$/) }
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
        stop = ((section + 1)...lines.size).find { |index| lines[index].match?(/\A[^\s#]/) } || lines.size
        stop -= 1 while stop > section + 1 && lines[stop - 1].match?(/\A(#.*)?\s*$/)
        stop
      end

      def taken_keys(schedule)
        parsed = YAML.safe_load(schedule, aliases: true)
        parsed.is_a?(Hash) && parsed[ENVIRONMENT].is_a?(Hash) ? parsed[ENVIRONMENT].keys : []
      rescue Psych::SyntaxError
        []
      end

      def entry(job, taken)
        key = taken.include?(job[:key]) ? "spree_#{job[:key]}" : job[:key]
        run = job[:class] ? "class: #{job[:class]}" : "command: #{job[:command].to_json}"

        "#{[*comment(job[:description]), "  #{key}:", "    #{run}", "    schedule: #{job[:schedule]}"].join("\n")}\n"
      end

      def comment(description)
        description.split.each_with_object(['  #']) do |word, wrapped|
          wrapped << '  #' if wrapped.last.length + word.length + 1 > WIDTH
          wrapped.last << " #{word}"
        end
      end
    end
  end
end
