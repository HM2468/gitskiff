module GitApi
  class RouteService < ::GitApi::AccessService
    def initialize(pwn)
      @pwn = pwn
    end

    def execute
      validate!
      success

    rescue ValidationError => ex
      error(ex.message)
    end

    private
    def validate!
      validate_subject!
    end

    def success
      {
        host: subject.storages,
        storage: subject.storages,
        path: full_path,
        rid: subject.id,
        rimeid: rime_id
      }
    end
  end
end
