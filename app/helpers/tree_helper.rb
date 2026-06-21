module TreeHelper
  def submodule_link(blob, ref, repository = @repository)
    submodule_data = submodule_data(blob, ref, repository)

    commit_id = if submodule_data[:commit_url].nil?
      submodule_data[:short_id]
                else
      link_to("#{submodule_data[:short_id]}", submodule_data[:commit_url], target: '_blank')
                end
    submodule_name = truncate(submodule_data[:name], length: 40)
    link_or_text = submodule_data[:tree_url].present? ? link_to(submodule_name, submodule_data[:tree_url], target: '_blank') : submodule_name
    [
        content_tag(:span, link_or_text),
        content_tag(:span, '@'),
        content_tag(:span, commit_id, class: 'monospace')
    ].join(' ').html_safe
  end

  def submodule_data(blob, ref, repository = @repository)
    urls = repository.submodule_links.for(blob, ref)

    {
      id: blob.id,
      short_id: blob.id[0, 7],
      name: blob.name,
      tree_url: urls&.web,
      commit_url: urls&.tree
    }
  end

  def tree_mobile_json_cache_key
    [ @repo.id, '@tree_mobile_json@', @ref, @path, @commit.id ].join(':')
  end

  def tree_data_cache_key
    [ @repo.id, '@tree_hash@', @ref, @path, @commit.id ].join(':')
  end

  def object_last_commit(object)
    @repo.repository.last_commit_for_path(@commit.id, object.path)
  end

  # Simple shortcut to File.join
  def tree_join(*args)
    File.join(*args.compact)
  end

  def flatten_tree(root_path, tree)
    tree.flat_path.sub(%r{\A#{Regexp.escape(root_path)}/}, '')
  end

  # add_span_for_simplified
  def add_span_for_simplified(pach)
    return [ nil, pach ] unless pach.rindex('/')

    [ pach[0...pach.rindex('/') + 1], pach[pach.rindex('/') + 1..-1] ]
  end

  def allowed_tree_edit?
    branch = @repo.fetch_protected_branch_by_name(@ref)

    if branch.try(:protected?)
      #  can?(current_user, :push_code_to_protected_branches, repo)
      branch.really_protected_allow_push?(current_user)
    elsif branch.try(:is_readonly?)
      false
    else
      can?(current_user, :push_code, @repo)
    end
  end

  def tree_breadcrumbs(path, max_links = 2, ref)
    if path
      part_path = ''
      parts = path.split("\/")

      yield('..', nil) if parts.count > max_links

      parts.each do |part|
        part_path = File.join(part_path, part) unless part_path.empty?
        part_path = part if part_path.empty?

        next unless parts.last(2).include?(part) if parts.count > max_links
        yield(part, tree_join(ref, part_path))
      end
    end
  end

  def up_dir_path(tree, ref)
    file = File.join(tree.path, '..')
    tree_join(ref, file)
  end

  def tree_data(tree)
    commit_count = @repo.repository.commit_count(@repo.default_branch)
    entries_count = tree.entries.count
    render_commit = (commit_count < 1000 && entries_count <= 25)
    recent_commit = object_last_commit(tree)
    is_too_many_entries = tree.too_many_entries?

    base_data = if @is_violation
                  { submodules: [], folders: [], files: [] }
                else
                  tree_base_data(tree, render_commit)
                end
    result = {
      recent_commit: (commit_base_data(recent_commit) if recent_commit),
      readme: (readme_data(tree.readme) if tree.readme),
      add_readme_tip: !(tree.readme || tree.up_dir?),
      file_list_empty: tree.path.nil? && tree.entries.count.zero?,

      up_dir: tree.up_dir?,
      up_dir_path: (repo_tree_path(@repo, up_dir_path(tree, @ref || @commit.id)) if tree.up_dir?),
      too_many_entries: is_too_many_entries,
      max_entries_count: Tree::MAX_ENTRIES_COUNT,
      remain_entries_count: is_too_many_entries ? tree.entries.count - Tree::MAX_ENTRIES_COUNT : 0,
      tree: base_data
    }
  end

  def tree_base_data(tree, render_commit = true)
    tree_hash_data = Rails.cache.fetch(tree_data_cache_key) do
      folders, files, submodules = tree.groups_entries
      if render_commit
        tree_commits_hash = @repo.repository.list_last_commits_for_tree(@commit.id, tree.path, offset: 0, limit: 25)
      else
        tree_commits_hash = {}
      end

      {
        submodules_data: submodules.map do |submodule|
          submodule_data = submodule_data(submodule, @ref).merge(
            commit: if (commit = tree_commits_hash[submodule.path]).present?
                      commit_base_data(commit)
                    end
          )

          if @team
            uri = URI.parse(submodule_data[:tree_url]) rescue nil
            if uri && uri.path.present? && Settings.gitskiff.host == uri.host
              repo_path = uri.path[1..-1]
              if @team.repos.find_with_namespace(repo_path)
                submodule_data[:in_team] = true
                submodule_data[:repo_path] = repo_path
              end
            end
          end

          submodule_data
        end,

        folders_data: folders.map do |tree|
          flat_name = flatten_tree(@path, tree)
          simplified = add_span_for_simplified(flat_name)

          {
            simplified_name: truncate(simplified[0], length: 60),
            name: truncate(simplified[1], length: 60),
            path: repo_tree_path(@repo, tree_join(@ref || @commit.id, tree.flat_path)),
            raw_path: tree.flat_path,
            commit: if (commit = tree_commits_hash[tree.path]).present?
                      commit_base_data(commit)
                    end
          }
        end,

        files_data: files.map do |blob|
          {
            name: truncate(blob.name, length: 40),
            path: repo_blob_path(@repo, tree_join(@ref || @commit.id, blob.path)),
            raw_path: blob.path,
            is_symlink: blob.mode == GitObject::MODE_LINK,
            commit: if (commit = tree_commits_hash[blob.path]).present?
                      commit_base_data(commit)
                    end
          }
        end
      }
    end

    set_readonly = ->(tree) { tree[:is_readonly] = @repo.path_readonly?(@ref, tree[:raw_path]) }

    {
      submodules: tree_hash_data[:submodules_data],
      folders: tree_hash_data[:folders_data].each(&set_readonly),
      files: tree_hash_data[:files_data].each(&set_readonly)
    }
  end

  def readme_data(readme)
    {
      name: readme.name,
      is_text: readme.text?,
      data: (if gitskiff_markup?(readme.name)
               markup(readme.name, readme.data, cache_key: readme_cache_key(readme))
             else
               h(readme.data)
             end if readme.text?)
    }
  end

  def readme_cache_key(blob)
    if File.extname(blob.name) != File.extname(blob.path)
      [ 'blob', @repo.path_with_namespace, blob.id, 'symlink_new' ]
    else
      [ 'blob', @repo.path_with_namespace, blob.id, 'new' ]
    end
  end
end
