module CommitLinkTicket
  extend ActiveSupport::Concern

  # Ticket ids the link / relate commands in commit messages point at. Only
  # tickets the user may link from this pull request count (linkable_tickets):
  # the active tickets bound to its repository.
  def commit_link_ticket_ids(messages, user = nil)
    idents = []
    messages.each do |message|
      if message =~ Gitskiff::TicketExtractor.new.commit_link_ticket_regex
        ticket_idents = Gitskiff::TicketExtractor.new.pr_relate_ticket(message)
        idents.concat(ticket_idents) if ticket_idents.present?
      end
    end
    return [] if idents.blank?

    linkable_tickets(user || updated_by).where_idents(idents.uniq).ids
  end
end
