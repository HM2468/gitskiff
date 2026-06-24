class DomainValidator
  # @example
  # constraints DomainValidator.new('team')
  # constraints DomainValidator.new(['team', 'm.team'])
  # constraints DomainValidator.new('team.gitskiff.com', tld_length: 2, function: :domain)
  def initialize(expect_domain, tld_length: 1, function: :subdomain)
    @expect_domains = [ expect_domain ].flatten
    @tld_length = tld_length
    @function = function
  end

  def matches?(request)
    @expect_domains.include? request.try(@function, @tld_length)
  end
end
