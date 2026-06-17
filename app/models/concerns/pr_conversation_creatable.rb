module PrConversationCreatable
  extend ActiveSupport::Concern

  def create_pr_conversation
    PrConversation.create(pr_conversation_attrs)
  end

  private

  def pr_conversation_attrs
    raise NotImplementedError, "#{self.class}#pr_conversation_attrs is not implemented"
  end
end
