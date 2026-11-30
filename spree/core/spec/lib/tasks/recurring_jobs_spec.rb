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

    expect { task.invoke }.to output(/schedules every Spree job/).to_stdout
  end

  it 'only lists what it would add on a dry run' do
    File.write(path, Spree::RecurringJobs.add_to('', all_but_one))

    stub_const('ENV', ENV.to_h.merge('DRY_RUN' => '1'))

    expect { task.invoke }.to output(/lacks 1 scheduled job/).to_stdout
    expect(File.read(path)).not_to include('Spree::Publications::AnnounceJob')
  end

  it 'only checks outside development, and fails naming what is missing' do
    File.write(path, Spree::RecurringJobs.add_to('', all_but_one))
    allow(Rails.env).to receive(:local?).and_return(false)

    expect { task.invoke }.to raise_error(SystemExit).
      and output(/lacks 1 scheduled job/).to_stdout.
      and output(/lacks announce_publications.*in development, commit the file and deploy/).to_stderr
    expect(File.read(path)).not_to include('Spree::Publications::AnnounceJob')
  end

  it 'passes outside development when nothing is missing' do
    File.write(path, Spree::RecurringJobs.add_to('', Spree::RecurringJobs.list))
    allow(Rails.env).to receive(:local?).and_return(false)

    expect { task.invoke }.to output(/schedules every Spree job/).to_stdout
  end

  it 'lists the jobs with their cron lines for an application on another scheduler' do
    allow(Rails.application.config.active_job).to receive(:queue_adapter).and_return(:sidekiq)

    expect { task.invoke }.to output(%r{no config/recurring\.yml.*Spree::Publications::AnnounceJob \(\*/5 \* \* \* \*\)}m).to_stdout
    expect(path).not_to exist
  end
end
