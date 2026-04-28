# encoding: UTF-8

module Crypt
  class << self
    def des_encrypt(des_key, des_text)
      des = OpenSSL::Cipher.new('DES-ECB')
      des.encrypt
      des.key = des_key[0..7]
      result = des.update(des_text)
      result << des.final
      str = ''
      result.each_byte { |c| str += ('%02x' % c) }
      str
    end

    def des_decrypt(des_key, des_text)
      des = OpenSSL::Cipher.new('DES-ECB')
      des.decrypt
      des.key = des_key[0..7]
      result = des.update([ des_text ].pack('H*'))
      result << des.final
      result
    end

    def des(params)
      key = '19328_et'
      str = ''

      params.each do |k, v|
        str = "#{str}#{'&' unless str.size < 1}#{k}=#{v}"
      end

      CGI.escape(Crypt.des_encrypt(key, str).upcase)
    end
  end
end
