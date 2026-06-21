module Gitskiff
  class PullRequestExtractor
    PULL_REQUEST_COMMENT_REGEX = Regexp.new('((?:[Rr][Ee]|[Cc]omment) +(?:(?:pullrequst? +)?!\d+(?:(?:, *| +and +)?))+)')

    def self.comment_pull_request_by_message(message)
      return [] if message.nil?
      statements = message.scan(PULL_REQUEST_COMMENT_REGEX)

      result = Hash.new
      statements.each do |statements|
        if statements.is_a? Array
          commands = statements.first.split
        else
          commands = statements.split
        end

        command = commands.first.downcase

        if commands.count >=2
          iid = commands[1][1..-1].to_i
          unless result[command.to_sym].is_a? Array
            result[command.to_sym] = Array.new
          end
          result[command.to_sym].push iid
        end
      end
      result
    end
  end
end
