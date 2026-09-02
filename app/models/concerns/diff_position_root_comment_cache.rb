module DiffPositionRootCommentCache
  extend ActiveSupport::Concern

  included do
    after_commit :expire_dp_root_comments_cache
  end

  module ClassMethods
    def dp_normal_root_comments_with_cache(diff_position)
      retries ||= 0
      ids = dp_root_comment_ids_with_caches(diff_position)
      Comment.find(ids).sort { |a, b| a.id <=> b.id }
    rescue ActiveRecord::RecordNotFound
      expire_dp_root_comments_cache(diff_position.id)
      retry if (retries += 1) < 2
    end

    def dp_root_comment_ids_with_caches(diff_position)
      Rails.cache.fetch(dp_root_comments_cache_key(diff_position.id), expires_in: 1.week) do
        diff_position.diff_file_normal_root_comments.ids
      end
    end

    def dp_root_comments_cache_key(diff_position_id)
      "dp_#{diff_position_id}_root_comments_cache_key"
    end

    def expire_dp_root_comments_cache(diff_position_id)
      Rails.cache.delete(dp_root_comments_cache_key(diff_position_id))
    end
  end

  def expire_dp_root_comments_cache
    if self.diff_position_id.present?
      self.class.expire_dp_root_comments_cache(self.diff_position_id)
    end
  end
end
