# frozen_string_literal: true

module CommitSerializer
    def serialize_commit(commit)
      return nil unless commit

      user = User.find_by_email(commit.author_email)
      {
        id:             commit.id,
        short_id:       commit.short_id,
        title:          commit.title,
        message:        commit.safe_message,
        authored_date:  commit.authored_date,
        committed_date: commit.committed_date,
        author: {
          name:       commit.author_name,
          email:      commit.author_email,
          username:   user&.username,
          avatar_url: user&.avatar_url
        }
      }
  end
end
