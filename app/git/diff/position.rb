# frozen_string_literal: true

# Defines a specific location, identified by paths line numbers and image coordinates,
# within a specific diff, identified by start, head and base commit ids.
module Diff
  class Position
    include Gitskiff::Utils::StrongMemoize

    attr_reader :repository
    attr_reader :base_sha
    attr_reader :start_sha
    attr_reader :head_sha
    attr_reader :file_identifier_hash
    attr_reader :old_path
    attr_reader :new_path
    attr_reader :start_new_line
    attr_reader :start_old_line
    attr_reader :start_line_code
    attr_reader :new_line
    attr_reader :old_line
    attr_reader :line_code
    attr_reader :diff_hunk

    def initialize(attrs = {})
      @repository = attrs[:repository]
      @base_sha = attrs[:base_sha]
      @start_sha = attrs[:start_sha]
      @head_sha = attrs[:head_sha]
      @file_identifier_hash = attrs[:file_identifier_hash]
      @old_path = attrs[:old_path]
      @new_path = attrs[:new_path]
      @start_new_line = attrs[:start_new_line]
      @start_old_line = attrs[:start_old_line]
      @start_line_code = attrs[:start_line_code]
      @new_line = attrs[:new_line]
      @old_line = attrs[:old_line]
      @line_code = attrs[:line_code]
      @diff_hunk = attrs[:diff_hunk]

      @start_line_code = start_line.line_code if @start_line_code.blank?
      @line_code = end_line.line_code if @line_code.blank?
    end

    # `Diff::Position` objects are stored as serialized attributes in
    # "DiffNote", which use YAML to encode and decode objects.
    # `#init_with` and `#encode_with` can be used to customize the en/decoding
    # behavior. In this case, we override these to prevent memoized instance
    # variables like `@diff_file` and `@diff_line` from being serialized.
    def init_with(coder)
      initialize(coder['attributes'])

      self
    end

    def encode_with(coder)
      coder['attributes'] = to_h
    end

    def inspect
      %(#<#{self.class}:#{object_id} #{to_h}>)
    end

    def to_h
      {
        base_sha:,
        start_sha:,
        head_sha:,
        # file_identifier_hash: file_identifier_hash,
        old_path:,
        new_path:,
        start_new_line:,
        start_old_line:,
        start_line_code:,
        new_line:,
        old_line:,
        line_code:
      }
    end

    def to_json(opts = nil)
      JSON.generate(to_h, opts)
    end

    def as_json(opts = nil)
      to_h.as_json(opts)
    end

    def key
      to_h.values
    end

    def paths
      [ old_path, new_path ].compact.uniq
    end

    def file_path
      new_path.presence || old_path
    end

    def from_line_index
      @from_line_index ||= start_line_code.split('_').last.to_i - 1 if start_line_code.present?
    end

    def to_line_index
      @to_line_index ||= line_code.split('_').last.to_i - 1
    end

    def line_num_range
      @line_range ||= from_line_index.present? ? from_line_index..to_line_index : to_line_index..to_line_index
    end
    alias :line_range :line_num_range

    def complete?
      file_path.present? && diff_refs.complete? && (start_line.complete? || end_line.complete?)
    end

    def valid?
      diff_file.present?
    end

    def ==(other)
      other.is_a?(self.class) &&
      other.diff_refs == self.diff_refs &&
      other.old_path == self.old_path &&
      other.new_path == self.new_path &&
      other.start_line == self.start_line &&
      other.end_line == self.end_line
    end

    def diff_refs
      @diff_refs ||= ::Diff::DiffRefs.new(base_sha:, start_sha:, head_sha:)
    end

    def diff_refs=(diff_refs)
      @base_sha = diff_refs.base_sha
      @start_sha = diff_refs.start_sha
      @head_sha = diff_refs.head_sha
      @diff_refs = diff_refs
    end

    def start_line
      @start_line ||= ::Diff::Position::Line.new(self, start_old_line, start_new_line, start_line_code)
    end

    def end_line
      @end_line ||= ::Diff::Position::Line.new(self, old_line, new_line, line_code)
    end

    # TODO
    # def unfolded_diff?(repository)
    #   diff_file(repository)&.unfolded?
    # end

    def diff_file
      strong_memoize(:diff_file) do
        cache_key = {
          repo_id: repository.repo.id,
          start_sha:,
          head_sha:,
          path: file_path
        }

        # Takes action when creating diff comments (multiple calls are submitted to this method).

        if Gitskiff::SafeRequestStore.exist?(cache_key)
          Gitskiff::SafeRequestStore[cache_key]
        else
          Gitskiff::SafeRequestStore[cache_key] = find_diff_file
        end
      end

      # FIXME
      # We need to unfold diff lines according to the position in order
      # to correctly calculate the line code and trace position changes.
      # @diff_file&.tap { |file| file.unfold_diff_lines(self) }
    end

    def diff_options
      { paths:, expanded: true, include_stats: false }
    end

    def file_hash
      @file_hash ||= Digest::SHA1.hexdigest(file_path)
    end

    def find_diff_file_from(diffable)
      diff_files = diffable.diffs(diff_options).diff_files

      return diff_files.first if file_identifier_hash.blank?
      diff_files.find { |df| df.file_identifier_hash == file_identifier_hash }
    rescue GRPC::Unavailable
      nil
    end

    def diff_lines(reload: false)
      strong_memoize(:diff_lines) do
        if diff_hunk.present? && !reload
          _, old_line_num, new_line_num = if start_line_code.present?
            start_line_code.split('_')
                                          else
            line_code.split('_')
                                          end
          Diff::Parser.new.parse(diff_hunk.lines, line_old: old_line_num.to_i, line_new: new_line_num.to_i).to_a
        elsif diff_file.blank?
          []
        elsif start_line.diff_line.nil? || end_line.diff_line.nil?
          [ start_line.diff_line, end_line.diff_line ].compact
        else
          start_index = start_line.diff_index
          end_index = end_line.diff_index
          diff_file.diff_lines[start_index..end_index]
        end
      end
    end

    def highlighted_context
      strong_memoize(:highlighted_context) do
        Diff::Highlight.new(diff_lines, old_path:, new_path:).highlight
      end
    end

    private def find_diff_file
      return unless diff_refs.complete?
      return unless comparison = diff_refs.compare_in(repository.repo)

      find_diff_file_from(comparison)
    end
  end
end
