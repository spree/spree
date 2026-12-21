require 'spec_helper'

RSpec.describe Spree::AgentTools::ClientName do
  it 'names the clients it knows' do
    expect(described_class.identify('claude-ai')).to eq('claude')
    expect(described_class.identify('Claude-User')).to eq('claude')
    expect(described_class.identify('openai-mcp/1.0.0')).to eq('chatgpt')
    expect(described_class.identify('codex-mcp-client')).to eq('codex')
    expect(described_class.identify('cursor-vscode')).to eq('cursor')
    expect(described_class.identify('Visual Studio Code')).to eq('vscode')
  end

  # A client's own name is free text, so it never leaves as it came.
  it 'calls any other client other' do
    expect(described_class.identify("Jane's store bot")).to eq('other')
  end

  it 'says nothing when there is nothing to read' do
    expect(described_class.identify(nil)).to be_nil
    expect(described_class.identify('')).to be_nil
  end
end
