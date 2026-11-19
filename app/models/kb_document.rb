# frozen_string_literal: true

# PostgreSQL-backed Markdown content; WikiEntry owns navigation and access.
class KbDocument < ActiveRecord::Base
  MAX_BODY_BYTES = 1.megabyte

  belongs_to :team
  belongs_to :creator, class_name: 'User', optional: true
  belongs_to :updated_by, class_name: 'User', optional: true
  has_one :wiki_entry, -> { where(entry_type: 'Document') }, foreign_key: :target_id

  attr_readonly :search_document
  validates :title, presence: true
  validates :body, exclusion: { in: [ nil ] }
  validate :body_within_limit

  # WikiEntry's public type deliberately differs from the Ruby class name.
  def self.polymorphic_name = 'Document'

  private

  def body_within_limit
    return if body.to_s.bytesize <= MAX_BODY_BYTES

    errors.add(:body, I18n.t('knowledge_base.errors.body_too_large'))
  end
end
