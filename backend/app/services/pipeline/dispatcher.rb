module Pipeline
  # Routes an inbound file to the right loader: JSON = redemption feed,
  # anything else = member profile (pipe flat file or a legacy CSV extract).
  module Dispatcher
    module_function

    def call(file_name:, content:, as_of_date: Date.current)
      loader = redemption_file?(file_name, content) ? RedemptionFeedLoader : MemberFileLoader
      loader.call(file_name: file_name, content: content, as_of_date: as_of_date)
    end

    def redemption_file?(file_name, content)
      File.extname(file_name.to_s).casecmp?(".json") || content.to_s.lstrip.start_with?("{", "[")
    end
  end
end
