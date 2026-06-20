module Network
  class Commit
    include ActionView::Helpers::TagHelper

    attr_reader :ref_names
    attr_accessor :time, :spaces, :parent_spaces

    def initialize(raw_commit, ref_names)
      @commit = raw_commit
      @time = -1
      @spaces = []
      @parent_spaces = []
      @ref_names = ref_names || []
    end

    def method_missing(m, *args, &block)
      @commit.send(m, *args, &block)
    end

    def space
      if @spaces.size > 0
        @spaces.first
      else
        0
      end
    end

    def parents(map)
      map.values_at(*@commit.parent_ids).compact
    end
  end
end
