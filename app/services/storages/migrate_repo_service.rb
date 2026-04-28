# frozen_string_literal: true

module Storages
  class MigrateRepoService < MigrateBaseService
    def repository
      target.repository
    end

    def reload_repository
      target.reload_repository
    end
  end
end
