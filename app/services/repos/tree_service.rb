# frozen_string_literal: true

module Repos
  class TreeService < Service::RepoBase
    include ExtractsPath
    include MarkupHelper

    def initialize(repo, current_user, ref_and_path:)
      super(repo, current_user)
      @ref, @path = extract_ref_and_path(ref_and_path)
    end

    def call
      return error('Branch or tag does not exist', http_status: 404) if repo.empty_repo?

      commit = repository.commit(@ref)
      return error('Branch or tag does not exist', http_status: 404) unless commit

      tree = repository.tree(commit.id, @path)
      folders, files, submodules = tree.groups_entries
      recent_commit = repository.last_commit_for_path(commit.id, tree.path)

      success(payload: {
        ref:             @ref,
        path:            @path,
        add_readme_tip:  !(tree.readme || tree.up_dir?),
        file_list_empty: tree.path.nil? && tree.entries.count.zero?,
        recent_commit:   CommitSerializer.hash_for(recent_commit),
        readme:          serialize_readme(tree.readme),
        up_dir:          tree.up_dir?,
        up_dir_path:     up_dir_path_for(tree),
        tree: {
          submodules: submodules.map { |sub| serialize_submodule(sub) },
          folders:    folders.map    { |t|   serialize_folder(t) },
          files:      files.map      { |b|   serialize_file(b) }
        }
      })
    end

    private

    # Blank for an empty repo (no default branch); call answers 404 then
    def extract_ref_and_path(raw)
      return [ '', '' ] if raw.blank?

      @repo = repo
      ref, path = extract_ref(raw)
      ref.strip!
      [ ref, path ]
    end

    def serialize_submodule(sub)
      urls = repository.submodule_links.for(sub, @ref)
      { name: sub.name, short_id: sub.id[0, 7], tree_url: urls&.web, commit_url: urls&.tree }
    end

    def serialize_folder(tree_entry)
      { name: tree_entry.flat_path, raw_path: tree_entry.flat_path,
        is_readonly: repo.path_readonly?(@ref, tree_entry.flat_path) }
    end

    def serialize_file(blob)
      { name: blob.name, raw_path: blob.path, blob_id: blob.id,
        is_symlink:  blob.mode == GitObject::MODE_LINK,
        is_readonly: repo.path_readonly?(@ref, blob.path) }
    end

    def serialize_readme(readme)
      return nil unless readme

      data = if readme.text?
               if gitskiff_markup?(readme.name)
                 render_markup(readme)
               else
                 CGI.escapeHTML(readme.data)
               end
             end

      { name: readme.name, is_text: readme.text?, data: }
    end

    def render_markup(readme)
      context = {
        filename:  readme.name,
        repo:,
        ref:       @ref,
        cache_key: [ repo.id, readme.id, 'readme' ]
      }
      Banzai::Renderer.blob_pre(readme.data, context)
    rescue StandardError
      CGI.escapeHTML(readme.data.to_s)
    end

    def up_dir_path_for(tree)
      return nil unless tree.up_dir?

      parent = File.dirname(@path)
      parent == '.' ? '' : parent
    end
  end
end
