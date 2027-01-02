require 'spec_helper'

RSpec.describe Spree::AgentTools::EventLog do
  let(:event_log) { described_class.new }

  before do
    allow(Rails.logger).to receive(:info)
    allow(Rails.logger).to receive(:warn)
  end

  # An intent or a feedback message is the agent's, and the agent may be
  # repeating what a buyer wrote. On one line it cannot pass for a log line
  # of its own.
  it 'writes an event on one line, whatever its payload holds' do
    event_log.emit(name: 'spree.agent_tools.feedback', payload: { message: "fine\n[Spree] forged line" })

    expect(Rails.logger).to have_received(:info).with(
      '[Spree] spree.agent_tools.feedback {"message":"fine\\n[Spree] forged line"}'
    )
  end

  it 'writes a stuck agent as a warning' do
    event_log.emit(name: 'spree.agent_tools.agent_stuck', payload: { tool: 'get_resource' })

    expect(Rails.logger).to have_received(:warn).with(/agent_stuck/)
  end

  it 'writes nothing when turned off' do
    allow(Spree::Config).to receive(:log_agent_tool_events).and_return(false)

    event_log.emit(name: 'spree.agent_tools.tool_call', payload: {})

    expect(Rails.logger).not_to have_received(:info)
  end
end
