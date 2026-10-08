module Repos
  module PushConfigs
    class ValidateCommitService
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
          file_size = content_size(action)
          unless push_config.check_file_size(file_size)
            display_size = '%.1f MB' % (file_size.to_f / (1024 * 1024))
            raise(
              Repos::PushConfigs::Errors::FileSizeLimit,
              ('The file `%{file}` (%{file_size}) is larger than %{limit} MB.' % { file: action[:file_path], file_size: display_size, limit: push_config.max_file_size })
            )
          end
        end
      end

      # Byte size of the committed content (base64 content is decoded)
      def content_size(action)
        content = action[:content].to_s
        content = Base64.decode64(content) if action[:encoding] == 'base64'
        content.bytesize
      end

      def push_config
        @push_config ||= repo.fetch_push_config_without_create
      end
    end
  end
end
