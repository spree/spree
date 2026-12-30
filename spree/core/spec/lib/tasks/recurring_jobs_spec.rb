require 'spec_helper'
require 'rake'
require 'tmpdir'

describe 'spree:install:recurring_jobs' do
  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'recurring_jobs.rake')
  end

  subject(:task) { Rake::Task['spree:install:recurring_jobs'] }

  around do |example|
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, 'config'))
      @root = Pathname.new(dir)
      example.run
    end
  end

  before do
    task.reenable
    allow(Rails).to receive(:root).and_return(@root)
  end

  let(:path) { @root.join('config', 'recurring.yml') }
  let(:all_but_one) { Spree::RecurringJobs.list.reject { |job| job[:key] == 'announce_publications' } }

  it 'adds the jobs the schedule lacks and says which' do
    File.write(path, Spree::RecurringJobs.add_to('', all_but_one))

    expect { task.invoke }.to output(/Added 1 scheduled job\(s\).*Spree::Publications::AnnounceJob.*commit it/m).to_stdout
    expect(File.read(path)).to include('Spree::Publications::AnnounceJob')
  end

  it 'says so when nothing is missing' do
    File.write(path, Spree::RecurringJobs.add_to('', Spree::RecurringJobs.list))

    expect { task.invoke }.to output(/runs every Spree job/).to_stdout
  end

  it 'only lists what it would add on a dry run' do
    File.write(path, Spree::RecurringJobs.add_to('', all_but_one))

    stub_const('ENV', ENV.to_h.merge('DRY_RUN' => '1'))

    expect { task.invoke }.to output(/lacks 1 job/).to_stdout
    expect(File.read(path)).not_to include('Spree::Publications::AnnounceJob')
  end

  it 'only checks outside development, and fails naming what is missing' do
    File.write(path, Spree::RecurringJobs.add_to('', all_but_one))
    allow(Rails.env).to receive(:local?).and_return(false)

    expect { task.invoke }.to raise_error(SystemExit).
      and output(/lacks 1 job/).to_stdout.
      and output(%r{does not schedule announce_publications.*in development, commit config/recurring\.yml and deploy}).to_stderr
    expect(File.read(path)).not_to include('Spree::Publications::AnnounceJob')
  end

  it 'passes outside development when nothing is missing' do
    File.write(path, Spree::RecurringJobs.add_to('', Spree::RecurringJobs.list))
    allow(Rails.env).to receive(:local?).and_return(false)

    expect { task.invoke }.to output(/runs every Spree job/).to_stdout
  end

  context 'on another scheduler' do
    before { File.write(@root.join('config', 'schedule.yml'), "ping:\n  cron: '* * * * *'\n  class: PingJob\n") }

    it 'lists the jobs with their cron lines in development and writes nothing' do
      expect { task.invoke }.to output(%r{Add these jobs to the scheduler.*Spree::Publications::AnnounceJob \(\*/5 \* \* \* \*\)}m).to_stdout
      expect(path).not_to exist
    end

    it 'fails on a deployed server while its schedule lacks a job' do
      allow(Rails.env).to receive(:local?).and_return(false)

      expect { task.invoke }.to raise_error(SystemExit).
        and output(/lacks/).to_stdout.
        and output(/Add them to its schedule and deploy/).to_stderr
    end

    it 'passes once its schedule mentions every job' do
      File.write(@root.join('config', 'schedule.yml'), Spree::RecurringJobs.add_to('', Spree::RecurringJobs.list))
      allow(Rails.env).to receive(:local?).and_return(false)

      expect { task.invoke }.to output(/runs every Spree job/).to_stdout
    end
  end

  it 'lists the jobs and passes when there is no schedule it can read' do
    hide_const('SolidQueue')
    allow(Rails.env).to receive(:local?).and_return(false)

    expect { task.invoke }.to output(/Add these jobs to the scheduler.*Spree::Publications::AnnounceJob/m).to_stdout
  end
end
