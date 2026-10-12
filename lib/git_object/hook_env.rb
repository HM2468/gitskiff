# frozen_string_literal: true

# Gitaly note: JV: no RPC's here.

module GitObject
  # Ephemeral (per request) storage for environment variables that some
  # Git commands need during internal API calls made from the Git
  # pre-receive push hook.
  #
  # See
  # for more information.
  #
  # This class is thread-safe via Gitskiff::SafeRequestStore.
  class HookEnv
    WHITELISTED_VARIABLES = %w[
      GIT_OBJECT_DIRECTORY_RELATIVE
      GIT_ALTERNATE_OBJECT_DIRECTORIES_RELATIVE
    ].freeze

    def self.set(gl_repository, env)
      return unless Gitskiff::SafeRequestStore.active?

      raise 'missing gl_repository' if gl_repository.blank?

      Gitskiff::SafeRequestStore[:gitskiff_git_env] ||= {}
      Gitskiff::SafeRequestStore[:gitskiff_git_env][gl_repository] = whitelist_git_env(env)
    end

    def self.all(gl_repository)
      return {} unless Gitskiff::SafeRequestStore.active?

      h = Gitskiff::SafeRequestStore.fetch(:gitskiff_git_env) { {} }
      h.fetch(gl_repository, {})
    end

    def self.to_env_hash(gl_repository)
      env = {}

      all(gl_repository).each do |key, value|
        next if value.nil?

        value = value.join(File::PATH_SEPARATOR) if value.is_a?(Array)
        env[key.to_s] = value
      end

      env
    end

    def self.whitelist_git_env(env)
      env.select { |key, _| WHITELISTED_VARIABLES.include?(key.to_s) }.with_indifferent_access
    end
  end
end
