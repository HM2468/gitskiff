# frozen_string_literal: true

module Repos
  class BlobService < Service::RepoBase
    include MarkupHelper

    RENDERABLE_TEXT_LIMIT = 2.megabytes

    def initialize(repo, current_user, blob_id:, ref: nil, path: nil)
      super(repo, current_user)
      @blob_id = blob_id
      @ref     = ref.presence
      @path    = path.presence
    end

    def call
      raw_blob = repository.raw_repository.blob_raw(@blob_id)
      return error('File does not exist', http_status: 404) unless raw_blob

      # blob_raw fetches content by oid only (no name/path); supplement from the path param
      raw_blob.name = File.basename(@path) if @path.present? && raw_blob.name.blank?
      raw_blob.path = @path               if @path.present? && raw_blob.path.blank?

      blob = Blob.decorate(raw_blob, repo)
      is_lfs = blob.lfs_pointer?

      last_commit = if @path.present? && @ref.present?
                      commit = repository.commit(@ref)
                      commit ? repository.last_commit_for_path(commit.id, @path) : nil
                    end

      success(payload: {
        ref:         @ref,
        blob_id:     @blob_id,
        path:        @path || blob.name.to_s,
        name:        blob.name,
        size:        blob.size,
        file_type:   detect_file_type(blob, is_lfs:),
        too_large:   too_large?(blob),
        is_binary:   blob.binary?,
        is_image:    blob.image?,
        is_text:     blob.text?,
        is_lfs:,
        lfs_oid:      (blob.lfs_oid if is_lfs),
        lfs_size:     (blob.lfs_size if is_lfs),
        is_symlink:  blob.symlink?,
        is_markup:   blob.name.present? && gitskiff_markup?(blob.name),
        is_ipynb:    blob.name.present? && gitskiff_ipynb?(blob.name),
        mime_type:   blob.mime_type,
        commit:      CommitSerializer.hash_for(last_commit),
        content:     render_content(blob, is_lfs:),
        raw_content: (blob.data if blob.text? && !too_large?(blob)),
        # Full bytes (up to the blob display limit) for the raw endpoint
        raw_data:    blob.data,
        language:    (language = detect_language(blob)),
        # Code view status line (blobs/show): line count and language name
        line_count:  (line_count(blob) if blob.text? && !too_large?(blob)),
        language_name: (Rouge::Lexer.find(language)&.title if language)
      })
    end

    private

    def detect_file_type(blob, is_lfs:)
      if is_lfs           then 'lfs'
      elsif blob.image?   then 'image'
      elsif blob.text?    then 'text'
      else 'binary'
      end
    end

    def too_large?(blob)
      blob.size > RENDERABLE_TEXT_LIMIT
    end

    def render_content(blob, is_lfs:)
      return nil if is_lfs
      return nil if blob.binary? && !blob.image?
      return nil if blob.text? && too_large?(blob)

      if blob.image?
        "data:#{blob.mime_type};base64,#{Base64.strict_encode64(blob.data)}"
      else
        render_text(blob)
      end
    end

    def render_text(blob)
      if gitskiff_markup?(blob.name)
        Markdown::Renderer.file(blob.data, repo:, ref: @ref, path: @path, blob: true,
                                cache_key: [ repo.id, @blob_id, @ref, @path ])
      elsif gitskiff_ipynb?(blob.name)
        parse_jupyter_notebook_children_of_markdown(blob.data)
      else
        render_code(blob)
      end
    rescue StandardError => e
      Rails.logger.warn "BlobService render error for #{blob.name}: #{e.message}"
      CGI.escapeHTML(blob.data.to_s)
    end

    def line_count(blob)
      data = blob.data.to_s
      return 0 if data.empty?

      data.count("\n") + (data.end_with?("\n") ? 0 : 1)
    end

    def detect_language(blob)
      return nil unless blob.text? && blob.name.present?
      Gitskiff::Highlight.new(blob.name, blob.data.to_s).lexer&.tag
    rescue StandardError
      nil
    end

    def render_code(blob)
      # CACHE_VERSION invalidates rendered HTML when the highlight pipeline
      # changes (palette, formatter, token enhancers).
      Rails.cache.fetch([ repo.id, @blob_id, 'blob_highlight', Gitskiff::Highlight::CACHE_VERSION ],
                        expires_in: 1.day) do
        Gitskiff::Highlight.highlight(blob.name, blob.data, line_numbers: true).html_safe
      end
    end
  end
end
