# frozen_string_literal: true

# The repository's LFS objects: a read-only code page next to the commits,
# branches, tags and releases pages, open to everyone who can read the
# repository (Repos::BaseController#load_repo) — the list and the download
# show what a clone hands out anyway. Pushing LFS objects takes Repo
# Developer (RepoPolicy#push_code!).
class Repos::LfsFilesController < Repos::BaseController
  # GET /:namespace/:repo_path/lfs_files
  def index
    @page = page_param
    per_page = PAGE_SIZE_MD

    service = Repos::LfsObjectsService.new(@repo)
    @lfs_data = service.list(page: @page, per_page:)
    paths_by_oid = service.paths_by_oid
    @paths_by_oid = @lfs_data['objects'].to_h { |o| [ o['oid'], paths_by_oid[o['oid']] || {} ] }
    # Branch badges default to the default branch plus the two most
    # recently updated branches; the rest expand via "show more".
    @visible_branches = service.branch_order.first(3)
    @branch_count = service.branch_count
    @scan_limit = Repos::LfsObjectsService::MAX_SCANNED_BRANCHES
  rescue Repos::LfsObjectsService::LfsServerUnavailable => e
    Gitskiff::AppLogger.error("repos/lfs_files#index: #{e.message}")
    flash.now[:alert] = t('repos.lfs_files.server_unavailable')
    @lfs_data = { 'total' => 0, 'total_size' => 0, 'objects' => [] }
    @paths_by_oid = {}
    @visible_branches = []
    @branch_count = 0
    @scan_limit = Repos::LfsObjectsService::MAX_SCANNED_BRANCHES
  end
end
