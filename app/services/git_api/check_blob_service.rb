module GitApi
  class CheckBlobService < ::GitApi::AccessService
    def initialize(*args)
      super
      @blob_oid = @params[:blob_oid]
      @blob_path = @params[:blob_path]
      @blob_size = @params[:blob_size]
      @commit_id = @params[:commit_id]
    end

    def execute
      validate!

      handle!
    rescue ValidationError => ex
      error(ex.message)
    end

    private

    def validate!
      validate_blob!
      validate_repo!
    end

    def validate_repo!
      raise_error!(MSG_RAW_ONLY_REPO) unless subject.is_a?(Repo)
      raise_error!(MSG_NOT_FOUND, STATUS_NOT_FOUND) if subject.nil?
    end

    def validate_blob!
      raise_error!(MSG_ACCESS_DENIED) if @commit_id.blank? || @blob_oid.blank? || @blob_path.blank? || @blob_size.blank?
    end

    def handle!
      return success unless subject.raw_block?(
        commit_id: @commit_id,
        blob_oid: @blob_oid,
        blob_path: @blob_path,
        wiki_blob: wiki?
      )
      raise_error!('', STATUS_BLOCK_RAW)
    end

    def success
      {
        result: STATUS_SUCCESS
      }
    end
  end
end
