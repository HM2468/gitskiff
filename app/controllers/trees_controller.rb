# frozen_string_literal: true

class TreesController < RepoResourceController
  before_action :set_ref_and_path, only: [ :show, :tree ]

  # GET /:namespace/:repo_path
  def show
    result = Repos::SummaryService.new(@repo, current_user, ref: @ref).call
    @summary = result

    if @repo.empty_repo?
      render :empty and return
    end

    tree_result = Repos::TreeService.new(@repo, current_user, ref_and_path: @ref).call
    if tree_result[:status] == :error
      @error = tree_result[:message]
      render :error, status: tree_result[:http_status] || :unprocessable_entity
      return
    end

    @tree = tree_result.payload
    respond_to do |fmt|
      fmt.html
      fmt.json { render json: tree_result.payload }
    end
  end

  # GET /:namespace/:repo_path/tree/*ref_and_path
  def tree
    result = Repos::TreeService.new(@repo, current_user, ref_and_path: params[:ref_and_path]).call
    if result[:status] == :error
      @error = result[:message]
      respond_to do |fmt|
        fmt.html { render :error, status: result[:http_status] || :unprocessable_entity }
        fmt.json { render json: { error: result[:message] }, status: result[:http_status] || :unprocessable_entity }
      end
      return
    end
    @tree = result.payload
    @summary = Repos::SummaryService.new(@repo, current_user, ref: result.payload[:ref]).call
    respond_to do |fmt|
      fmt.html { render :show }
      fmt.json { render json: result.payload }
    end
  end

  # GET /:namespace/:repo_path/files/search?ref=...&q=...
  def files_search
    ref   = params[:ref].presence || @repo.default_branch
    query = params[:q].to_s.strip

    return render json: { files: [] } if query.blank?

    pattern = Regexp.new(Regexp.escape(query), Regexp::IGNORECASE)
    entries = @repo.repository.raw_repository.ls_tree(ref, recursive: true, trees: true)
                   .select { |e| e.path.to_s =~ pattern }

    ranked = entries.sort_by do |e|
      name = File.basename(e.path.to_s)
      if name.downcase == query.downcase then 0
      elsif name =~ pattern             then 1
      else                                   2
      end
    end

    files = ranked.first(50).map do |e|
      { path: e.path.to_s, blob_id: e.id, type: e.type.to_s }
    end

    render json: { files: }
  end

  # GET /:namespace/:repo_path/refs?type=branches|tags&q=filter
  def refs
    default_branch = @repo.default_branch

    if params[:type] == 'tags'
      tags = @repo.repository.tags
      q    = params[:q].to_s.strip.downcase
      tags = tags.select { |t| t.name.downcase.include?(q) } if q.present?

      render json: {
        type:           'tags',
        default_branch:,
        refs:           tags.map { |t|
          commit = t.dereferenced_target
          {
            name:           t.name,
            committed_date: commit&.committed_date,
            message:        commit&.safe_message&.lines&.first&.strip
          }
        }
      }
    else
      result = Repos::Branches::ListService.new(@repo, current_user).call(
        scope:    'all',
        search:   params[:q].to_s.presence,
        page:     1,
        per_page: 100
      )

      render json: {
        type:           'branches',
        default_branch:,
        refs:           result.payload[:branches].map { |b|
          commit = b.commit
          {
            name:           b.name,
            committed_date: commit&.committed_date,
            message:        commit&.safe_message&.lines&.first&.strip
          }
        }
      }
    end
  end

  # GET /:namespace/:repo_path/logs_tree/*ref_and_path
  def logs_tree
    result = Repos::LogsTreeService.new(
      @repo, current_user,
      ref_and_path: params[:ref_and_path],
      offset:       params[:offset].to_i
    ).call

    if result[:status] == :error
      render plain: result[:message], status: result[:http_status] || :unprocessable_entity
      return
    end

    render json: RepoLogsTreeSerializer.new(result.payload).as_json
  end

  private

  def set_ref_and_path
    @ref = params[:ref] || @repo.default_branch
  end
end
