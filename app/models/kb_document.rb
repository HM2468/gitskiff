# frozen_string_literal: true

# PostgreSQL-backed Markdown content; KbEntry owns navigation and access.
# == Schema Information
#
# Table name: kb_documents
#
#  id               :bigint(8)        not null, primary key
#  body             :text             default(""), not null
#  content_saved_at :datetime
#  lock_version     :integer          default(0), not null
#  search_document  :tsvector
#  title            :string           default(""), not null
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  creator_id       :integer
#  team_id          :bigint(8)        not null
#  updated_by_id    :integer
#
# Indexes
#
#  index_kb_documents_on_search_document  (search_document) USING gin
#  index_kb_documents_on_team_id          (team_id)
#
# Foreign Keys
#
#  fk_rails_...  (team_id => teams.id) ON DELETE => cascade
#
class KbDocument < ActiveRecord::Base
  MAX_BODY_BYTES = 1.megabyte

  belongs_to :team
  belongs_to :creator, class_name: 'User', optional: true
  belongs_to :updated_by, class_name: 'User', optional: true
  has_one :kb_entry, -> { where(entry_type: 'Document') }, foreign_key: :target_id

  attr_readonly :search_document
  validates :title, presence: true
  validates :body, exclusion: { in: [ nil ] }
  validate :body_within_limit

  # KbEntry's public type deliberately differs from the Ruby class name.
  def self.polymorphic_name = 'Document'

  private

  def body_within_limit
    return if body.to_s.bytesize <= MAX_BODY_BYTES

    errors.add(:body, I18n.t('knowledge_base.errors.body_too_large'))
  end
end
