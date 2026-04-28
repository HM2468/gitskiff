# frozen_string_literal: true

module Storages
  class MigrateBaseService
    attr_reader :target

    def initialize(target)
      @target = target
    end

    def execute
      return success if target.hashed_disk_path?

      hashed_disk_path = target.hashed_disk_path

      if repository.exists?
        log('step 1. exists, rename')
        repository.rename(hashed_disk_path + '.git')
      else
        log('step 1. not exists')
      end

      log('step 2. update_column')
      target.update_column(:disk_path, hashed_disk_path)

      reload_repository

      if repository.exists?
        log('step 3. exists')
        success
      else
        log('step 3. not exists')
        error(
          gl_repository: target.gl_repository,
          error: 'not exists',
          exists: false,
          storages: target.storages,
          disk_path: target.disk_path)
      end
    end

    def repository
      raise NotImplementedError
    end

    def reload_repository
      raise NotImplementedError
    end

    def log(message)
      Gitskiff::StorageLogger.info({ **meta, message: })
    end

    def meta
      @meta ||= {
        gl_repository: target.gl_repository,
        old_disk_path: target.disk_path,
        new_disk_path: target.hashed_disk_path
      }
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
  end
end
