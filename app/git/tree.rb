# frozen_string_literal: true

class Tree < SimpleDelegator
  attr_accessor :raw, :sha, :path, :oid, :repository

  MAX_ENTRIES_COUNT  = 1000
  COMPOSER_FILE_NAME = 'composer.json'

  # @param repository [Repository]
  # @param sha [String]
  # @param path [String, nil]
  # @param recursive [Boolean]
  def initialize(repository, sha, path = nil, recursive = false, pagination_params = nil)
    @repository = repository
    @sha = sha.try(:id) || sha.try(:oid) || sha
    @path = path.blank? ? nil : path
    @raw = GitObject::Tree.where(@repository, @sha, @path, recursive, pagination_params)
    super(@raw)
  end

  # @param name [Regexp, String]
  # @param type [Array|Symbol] `:blob` `:tree` `:commit`
  # @return [GitObject::TreeEntry, nil]
  def find_entry(name, type = :blob)
    type = Array.wrap(type)

    if name.is_a?(Regexp)
      @raw.entries.find { |e| type.include?(e.type) && e.name =~ name }
    else
      @raw.entries.find { |e| type.include?(e.type) && e.name.casecmp(name) == 0 }
    end
  end

  def too_many_entries?(limit = MAX_ENTRIES_COUNT)
    @raw.entries.count > limit
  end

  def groups_entries(limit = MAX_ENTRIES_COUNT)
    submodules_count = @raw.submodules.count
    trees_count = @raw.trees.count
    blobs_count = @raw.blobs.count

    if too_many_entries?(limit)
      submodules_count = [ submodules_count, limit ].min
      limit -= submodules_count

      trees_count = [ trees_count, limit ].min
      limit -= trees_count

      blobs_count = [ blobs_count, limit ].min
    end

    [ @raw.trees.take(trees_count), @raw.blobs.take(blobs_count), @raw.submodules.take(submodules_count) ]
  end

  def tree?
    !!@raw&.tree?
  end

  def no_app_conf?
    find_entry('app.conf').nil?
  end

  def has_readme?
    result = !!@raw.get_entry(readme_regs)

    if !result && find_entry('docs', :tree).present?
      path = if @path.present?
               "#{@path}/docs"
             else
               'docs'
             end
      result = ::Tree.new(@repository, @sha, path)&.has_readme?
    end

    result
  end

  def readme
    return @readme if defined?(@readme)

    @readme = @raw.get_blob(readme_regs)
    @readme = @readme&.get_target(repository) || @readme

    if @readme.nil? && find_entry('docs', :tree).present?
      path = if @path.present?
               "#{@path}/docs"
             else
               'docs'
             end
      @readme = ::Tree.new(@repository, @sha, path)&.readme
    end

    @readme
  end

  def yamls
    @yamls ||= @raw.get_blobs_with_suffix('.yml')
  end

def contributing
    entry = @raw.get_entry(filename_regs('contributing'))
    entry.name if entry
  end

  def ticket_template
    @raw.get_blob(filename_regs('ticket_template')) rescue nil
  end

  def pull_request_template
    @raw.get_blob(filename_regs('pull_request_template')) rescue nil
  end

  def ticket_guidelines
    @raw.get_blob(filename_regs('ticket_guidelines')) rescue nil
  end

  def pom_xml
    entry = find_entry('pom.xml')
    entry.name if entry
  end

  def composer_json
    raw.get_blob([ COMPOSER_FILE_NAME ])
  end

  def violation?
    return false unless !@raw&.entries.nil? && @raw.entries.length == 1

    @raw.entries[0].name == 'violation_name' && @raw.entries[0].path == 'violation_path'
  end

  # Ensure the path is in "path/" format
  def ensured_path
    File.join(path || '', '')
  end

  protected

  def filename_regs(filename)
    simplified_chinese = %w[zh CH cn zh-cn zh_cn].join('|')
    traditional_chinese = %w[zh-hk zh-yue zh_hk zh_tw zh_yue].join('|')
    english = %w[en].join('|')

    local_language = case I18n.locale.to_s
                     when 'zh-CN'
                       simplified_chinese
                     else
                       english
                     end

    gitskiff_exclusive = %w[gitskiff].join('|')
    extra_name = %w[mdown md mkdn mdwn markdown textile rdoc creole mediawiki rst rest adoc asciidoc pod org txt html htm].join('|')

    regs = []
    regs << "^#{filename}(_|-|\\.)(#{local_language})(\\.(#{extra_name}))?$"
    regs << "^#{filename}(\\.(#{extra_name}))$"
    regs << "^#{filename}(_|-|\\.)(#{simplified_chinese}|#{traditional_chinese}|#{english})(\\.(#{extra_name}))?$"
  end

  def readme_regs
    @readme_regs ||= begin
      regs = filename_regs('readme')

      regs << '^readme$'
    end
  end
end
