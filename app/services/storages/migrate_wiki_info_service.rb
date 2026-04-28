# frozen_string_literal: true

module Storages
  class MigrateWikiInfoService < MigrateBaseService
    def repository
      target.wiki.repository
    end

    def reload_repository
      target.wiki.reload_repository
    end
  end
end
