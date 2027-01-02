module Spree
  module AgentTools
    # Names the kind of AI client an agent runs in, such as `claude` or
    # `cursor`, from the name the client software gives itself (MCP's
    # `clientInfo`) or its User-Agent header.
    #
    # Only names on this list ever leave the installation. Anything else is
    # `other`, because a client's own name is free text.
    module ClientName
      KNOWN = {
        'claude' => /claude|anthropic/i,
        'codex' => /codex/i,
        'chatgpt' => /chatgpt|openai/i,
        'cursor' => /cursor/i,
        'vscode' => /visual studio code|vscode|copilot/i,
        'windsurf' => /windsurf|codeium/i,
        'gemini' => /gemini/i,
        'zed' => /\bzed\b/i,
        'goose' => /goose/i,
        'cline' => /cline/i,
        'mcp_inspector' => /inspector/i
      }.freeze
      NAMES = (KNOWN.keys + ['other']).freeze

      # @param text [String, nil]
      # @return [String, nil] one of {NAMES}, or nil when there was nothing to read
      def self.identify(text)
        text = text.to_s.first(200)
        return if text.blank?

        KNOWN.find { |_name, pattern| text.match?(pattern) }&.first || 'other'
      end
    end
  end
end
