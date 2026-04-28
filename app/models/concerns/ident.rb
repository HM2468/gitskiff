module Ident
  extend ActiveSupport::Concern
  included do
    after_create :generate_ident
  end

  def generate_ident
    ident = "#{self.class.name[0]}#{capital_from(self.id)}"
    self.update_column(:ident, ident)
  end

  private

  def number_from(capitals)
    number = 0
    decimal = 1

    capitals.chars.reverse.each do |c|
      number += value_of(c) * decimal
      decimal *= 36
    end

    number
  end

  def capital_from(number)
    capitals = ''
    return capitals if number.blank?

    while number > 35 do
      modulo = number % 36
      capitals = char_of(modulo) + capitals
      number = number / 36
    end

    capitals = char_of(number) + capitals
    capitals
  end

  def value_of(char)
    char.ord < 58 ? char.ord - 48 : char.ord - 55
  end

  def char_of(number)
    (number < 10 ? number + 48 : number + 55).chr
  end
end
