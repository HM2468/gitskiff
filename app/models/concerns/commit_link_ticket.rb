module CommitLinkTicket
  extend ActiveSupport::Concern

  def commit_link_ticket_ids(messages)
    idents = []
    messages.each do |message|
      if message =~ Gitskiff::TicketExtractor.new.commit_link_ticket_regex
        ticket_idents = Gitskiff::TicketExtractor.new.pr_relate_ticket(message)
        idents.concat(ticket_idents) if ticket_idents.present?
      end
    end
    ids = self.target_repo.tickets.where(ident: idents.uniq).ids if idents.present?
    ids.presence || []
  end
end
