# frozen_string_literal: true

module Storages
  class CheckService
    attr_reader :target

    def initialize(target)
      @target = target
    end

    def execute
      return success if exists?(target.storages, target.disk_path)

      storages_list.each do |storages|
        disk_path_list.each do |disk_path|
          next if skip?(storages, disk_path)
          next unless exists?(storages, disk_path)

          return error(
            gl_repository: target.gl_repository,
            error: 'repository compute_* != attributes',
            exists: true,
            storages:,
            disk_path:)
        end
      end

      error(
        gl_repository: target.gl_repository,
        error: 'repository compute_* == attributes',
        exists: false)
    end

    def error(message)
      {
        message:,
        status: :error
      }
    end

    def success(pass_back = {})
      pass_back[:status] = :success
      pass_back
    end

    private

    def exists?(storages, disk_path)
      Gitskiff::Git::Repository.new(storages, disk_path, target.gl_repository).exists?
    end

    def skip?(storages, disk_path)
      target.storages == storages && target.disk_path == disk_path
    end

    def storages_list
      [ target.storages, target.legacy_storages ].compact.uniq
    end

    def disk_path_list
      [ target.disk_path, target.hashed_disk_path, target.legacy_disk_path ].compact.uniq
    end
  end
end
