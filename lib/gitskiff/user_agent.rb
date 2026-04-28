module Gitskiff
  class UserAgent
    # https://zhuanlan.zhihu.com/p/439985128
    # Google => googlebot
    # 360 => 360Spider
    SPIDER_USER_AGENT = %w[spider bingbot googlebot]

    def self.from_browser?(user_agent_header)
      user_agent(user_agent_header).class != ::UserAgent::Browsers::Base
    end

    def self.from_spider?(user_agent_header)
      SPIDER_USER_AGENT.each do |ua|
        return true if user_agent_header.to_s.downcase.include?(ua)
      end
      false
    end

    def self.user_agent(user_agent_header)
      # @see https://github.com/gshutler/useragent/blob/v0.16.10/lib/user_agent.rb#L18-#L20
      if user_agent_header.present?
        ::UserAgent.parse(user_agent_header)
      else
        ::UserAgent::Browsers::Base.new
      end
    end
  end
end
