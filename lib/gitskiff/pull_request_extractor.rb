module Gitskiff
  # Pull request commands in commit messages ("re !3", "comment !3, !4 and
  # !5"): every listed pull request number is taken, keyed by the command.
  class PullRequestExtractor
    def self.comment_pull_request_by_message(message)
      return {} if message.nil?

      message.scan(Regex::COMMIT_PULL_REQUEST_COMMENT).each_with_object({}) do |(statement), result|
        command = statement.split.first.downcase.to_sym
        (result[command] ||= []).concat(statement.scan(/!(\d+)/).flatten.map(&:to_i)).uniq!
      end
    end
  end
end
