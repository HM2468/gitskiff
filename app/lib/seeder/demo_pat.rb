# frozen_string_literal: true

require 'fileutils'

module Seeder
  # One personal access token per demo account — the super admin and the six
  # demo-team members — for API checks, git over HTTP and the demo-video
  # pipeline (the separate demo-video-gen checkout reads tmp/pat_<user>).
  #
  # Idempotent. A still-valid raw token — one passed in `prior`, or the one in
  # tmp/pat_<user> (gitignored) — is reused: PersonalAccessToken.authenticate
  # is a direct DB lookup, so this works with the HTTP stack down. Otherwise a
  # token is created and its raw value, the only copy (the DB keeps a digest),
  # written to tmp/pat_<user>; a lost raw token is never recovered, it is
  # replaced. The demo user seed calls this with notify: false — seeds never
  # notify — and the demo:create_pat rake task with the
  # system.access_token_created email the web UI sends.
  class DemoPat
    DEFAULT_NAME   = 'demo-video-gen'
    DEFAULT_SCOPES = %w[repo:write].freeze
    DEFAULT_EXPIRY = 'never'

    class << self
      # ENV as demo:create_pat documents it; raises ArgumentError on a bad value
      def options
        expiry = ENV['PAT_EXPIRY_DAYS'].presence || DEFAULT_EXPIRY
        unless PersonalAccessToken::EXPIRY_OPTIONS.key?(expiry)
          raise ArgumentError, "PAT_EXPIRY_DAYS must be one of: #{PersonalAccessToken::EXPIRY_OPTIONS.keys.join(', ')}"
        end

        scopes = (ENV['PAT_SCOPES'].presence || DEFAULT_SCOPES.join(',')).split(',').map(&:strip).reject(&:blank?)
        raise ArgumentError, 'PAT_SCOPES is empty' if scopes.empty?

        { name: ENV['PAT_NAME'].presence || DEFAULT_NAME, scopes:, expiry: }
      end

      # Returns { token:, raw:, created: } — the user's usable token, its raw
      # value and whether it was created now
      def ensure!(user, prior: nil, notify: true, name: DEFAULT_NAME, scopes: DEFAULT_SCOPES, expiry: DEFAULT_EXPIRY)
        file = Rails.root.join('tmp', "pat_#{user.username}")
        read = -> { File.file?(file) ? File.read(file).strip : nil }

        raw, pat = [ prior, read.call ].compact.uniq
                     .map { |candidate| [ candidate, PersonalAccessToken.authenticate(candidate) ] }
                     .find { |_, token| token&.user_id == user.id }
        if pat
          File.write(file, "#{raw}\n") unless read.call == raw
          return { token: pat, raw:, created: false }
        end

        # An older token of the name (revoked or expired) keeps it; a timestamp
        # suffix tells the new one apart
        token_name = name
        token_name = "#{name}-#{Time.current.strftime('%Y%m%d%H%M%S')}" while user.personal_access_tokens.exists?(name: token_name)

        token = user.personal_access_tokens.build(name: token_name, scopes:, expiry:)
        token.skip_notify = true unless notify
        token.save!
        FileUtils.mkdir_p(File.dirname(file))
        File.write(file, "#{token.raw_token}\n")
        { token:, raw: token.raw_token, created: true }
      end

      # gsk_2845...ac60: enough to recognise a token, never its value
      def mask(raw) = "#{raw[0, 8]}...#{raw[-4, 4]}"
    end
  end
end
