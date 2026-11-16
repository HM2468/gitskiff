# frozen_string_literal: true

module GitObject
  class User
    attr_reader :username, :name, :email, :gl_id

    def self.from_gitskiff(gitskiff_user)
      user_hash = gitskiff_user.to_hash
      new(user_hash[:user], user_hash[:name], user_hash[:email], "user-#{user_hash[:id]}")
    end

    def self.from_gitaly(gitaly_user)
      new(
        nil,
        Gitskiff::EncodingHelper.encode!(gitaly_user.name),
        Gitskiff::EncodingHelper.encode!(gitaly_user.email),
        nil
      )
    end

    def initialize(username, name, email, gl_id)
      @username = username
      @name = name
      @email = email
      @gl_id = gl_id
    end

    def ==(other)
      [ username, name, email, gl_id ] == [ other.username, other.name, other.email, other.gl_id ]
    end

    def to_gitaly
      # gl_id/gl_username feed gitaly's hooks payload (UserDetails); without
      # them the hook manager rejects web operations with "user ID not set".
      # timezone (IANA name) sets the offset of commits gitaly creates for web
      # operations; empty would record them as +0000.
      Gitaly::User.new(
        gl_id: gl_id.to_s,
        gl_username: username.to_s,
        name: name.b,
        email: email.b,
        timezone: Time.zone.tzinfo.name
      )
    end

    def to_hash
      return if email.nil? || name.nil?
      {
        email:,
        name:,
        time: Time.current
      }
    end
  end
end
