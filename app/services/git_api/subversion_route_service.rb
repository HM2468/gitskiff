module GitApi
  class SubversionRouteService < ::GitApi::AccessService
    def initialize(pwn)
      @pwn = pwn
    end

    def call
      validate!
      success

    rescue ValidationError => ex
      error(ex.message)
    end

    private
    def validate!
      validate_subject!
    end

    def validate_subject!
      raise_error!(MSG_REPO_NOT_FOUND) if subject.nil?
    end

    def success
      {
        result: STATUS_SUCCESS,
        host: subject.storages,
        path: full_path,
        rid: subject.id,
        rimeid: rime_id
      }
    end
  end
end
