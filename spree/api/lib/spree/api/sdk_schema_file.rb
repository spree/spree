module Spree
  module Api
    # Plain JSON describing something the SDKs type but the API reference does
    # not carry. `scripts/sdk-types/generate.mts` writes the TypeScript from
    # it, so nothing past this file needs Rails.
    #
    # The including class defines `PATH` and `data`. The committed files are
    # refreshed by `rake typelizer:generate`.
    module SdkSchemaFile
      # @return [String] the file's contents
      def render
        "#{JSON.pretty_generate(data)}\n"
      end

      # @param root [Pathname] the monorepo root
      # @return [void]
      def write!(root)
        File.write(root.join(self.class::PATH), render)
      end
    end
  end
end
