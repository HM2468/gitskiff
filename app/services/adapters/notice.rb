# frozen_string_literal: true

# Adapter module for notification/notice queries.
# Thin pass-through; call sites provide SQL blocks as fallbacks.
module Adapters
  module Notice
    extend self

    def notice_list(*args, &sql_block)
      raise ArgumentError, 'SQL fallback block required' unless block_given?
      sql_block.call
    end

    def unread_count(*args, &sql_block)
      raise ArgumentError, 'SQL fallback block required' unless block_given?
      sql_block.call
    end
  end
end

# Backward-compatibility alias — remove after all callers are updated.
NoticeAdaptService = Adapters::Notice
