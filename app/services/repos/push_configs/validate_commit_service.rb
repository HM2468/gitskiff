require 'objspace'

module Repos
  module PushConfigs
    class ValidateCommitService
      include ObjectSpace

      attr_reader :repo, :user

      def initialize(user, repo, commit_options)
        @user, @repo, @options = user, repo, commit_options
      end

      # @raise Repos::PushConfigs::Errors::BaseError
      def perform!
        return unless push_config.present?
        return unless push_config.allow_invoke?(repo, user)

        validate_email!
        validate_message!
        validate_file_size!
      end

      private

      def validate_email!
        email = @options[:author_email] || user&.email
        return unless email

        unless push_config.check_email_suffix(email)
          raise(
            Repos::PushConfigs::Errors::EmailSuffix,
            ('Email suffix error, git email suffix does not match \'%{suffix}\'' % { suffix: push_config.author_email_suffix })
          )
        end
      end

      def validate_message!
        return unless @options[:message]

        unless push_config.check_commit_message(@options[:message])
          raise(
            Repos::PushConfigs::Errors::MessageFormat,
            ('The commit message does not match the regex `%{regex}`.' % { regex: push_config.commit_message_regex })
          )
        end
      end

      def validate_file_size!
        return unless @options[:actions]

        @options[:actions].each do |action|
          file_size = memsize_of(action[:content])
          unless push_config.check_file_size(file_size)
            display_size = '%.1f' % (file_size.to_f / 1024 * 1024)
            raise(
              Repos::PushConfigs::Errors::FileSizeLimit,
              ('The file `%{file}` (%{file_size}) is larger than %{limit} MB.' % { file: action[:file_path].try('[]', (1..)), file_size: display_size, limit: push_config.max_file_size })
            )
          end
        end
      end

      def push_config
        @push_config ||= repo.fetch_push_config_without_create
      end
    end
  end
end
