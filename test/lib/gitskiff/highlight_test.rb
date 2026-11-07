# frozen_string_literal: true

require 'test_helper'

class Gitskiff::HighlightTest < ActiveSupport::TestCase
  # Returns the css class of the span whose text is exactly `name`, if any.
  def rendered_span(name, source, filename)
    html = Gitskiff::Highlight.highlight(filename, source, line_numbers: false)
    html.split(/(?=<span)/).each do |chunk|
      cls = chunk[/class="([^"]*)"/, 1]
      return cls if cls && chunk.include?(">#{name}<")
    end
    nil
  end

  test 'Ruby statement-level method calls render as Name.Function' do
    source = <<~RUBY
      source "https://rubygems.org"
      git_source(:github)
      group :development do
        gem "rails", "~> 8.1.4"
      end
    RUBY

    %w[source git_source group gem].each do |call|
      assert_equal 'nf', rendered_span(call, source, 'Gemfile'),
                   "expected #{call} to be highlighted as a method call"
    end
  end

  test 'Ruby variables and receivers keep the default color' do
    source = <<~RUBY
      x = 5
      arr[0] = 1
      user = current.name
      message = "hi \#{repo}"
    RUBY

    %w[x arr user repo message].each do |local|
      assert_equal 'n', rendered_span(local, source, 'script.rb'),
                   "expected #{local} to stay a plain Name"
    end
  end

  test 'Go qualified calls after a dot render as Name.Function' do
    source = <<~GO
      package main

      import "fmt"

      func main() {
      	fmt.Println("hi", count)
      }
    GO

    assert_equal 'nf', rendered_span('Println', source, 'main.go')
    assert_equal 'n', rendered_span('count', source, 'main.go')
    assert_equal 'n', rendered_span('fmt', source, 'main.go')
  end

  test 'JavaScript and TypeScript property access after a dot renders as Name.Function' do
    js = <<~JS
      const n = list.length;
      el.classList.add("on");
    JS
    ts = <<~TS
      const n = list.length;
    TS

    %w[length classList].each do |prop|
      assert_equal 'nf', rendered_span(prop, js, 'app.js'), prop
      assert_equal 'nf', rendered_span(prop, ts, 'app.ts'), prop if prop == 'length'
    end
    assert_equal 'nx', rendered_span('el', js, 'app.js')
  end

  test 'Python dotted names after a dot render as Name.Function' do
    source = <<~PY
      import os
      run()
      x = compute(3)
      joined = os.path.join(a, b)
    PY

    assert_equal 'nf', rendered_span('path', source, 'app.py')
    # Rouge already types statement-level calls; locals stay plain.
    assert_equal 'n', rendered_span('joined', source, 'app.py')
    assert_equal 'n', rendered_span('a', source, 'app.py')
  end

  test 'C function calls with arguments render as Name.Function' do
    source = <<~C
      #include <stdio.h>
      int main(void) {
        printf("hi\\n");
        node->next = head;
        return 0;
      }
    C

    assert_equal 'nf', rendered_span('printf', source, 'main.c')
    assert_equal 'n', rendered_span('next', source, 'main.c')
    assert_equal 'n', rendered_span('node', source, 'main.c')
  end

  test 'C++ calls and names after the scope operator render as Name.Function' do
    source = <<~CPP
      #include <iostream>
      int main() {
        std::cout << "hi" << std::endl;
        calc(42);
        return 0;
      }
    CPP

    assert_equal 'nf', rendered_span('cout', source, 'main.cpp')
    assert_equal 'nf', rendered_span('calc', source, 'main.cpp')
    assert_equal 'n', rendered_span('std', source, 'main.cpp')
  end

  test 'Java member calls render as Name.Function' do
    source = <<~JAVA
      public class Main {
        public static void main(String[] args) {
          System.out.println("hi");
          helper.run();
        }
      }
    JAVA

    %w[println run].each do |call|
      assert_equal 'nf', rendered_span(call, source, 'Main.java'), call
    end
    assert_equal 'n', rendered_span('helper', source, 'Main.java')
  end

  test 'enhancer applies only to languages with registered rules' do
    %w[ruby go javascript typescript python c cpp java].each do |tag|
      assert Gitskiff::TokenEnhancer.enhance?(Rouge::Lexer.find_fancy(tag)), tag
    end
    # Rouge's shell lexer emits command lines as plain Text, so shell cannot
    # be enhanced by token promotion.
    refute Gitskiff::TokenEnhancer.enhance?(Rouge::Lexer.find_fancy('shell'))
  end

  test 'languages without rules pass the token stream through untouched' do
    source = 'cd /tmp && make build'
    lexer = Rouge::Lexer.find_fancy('shell')
    original = lexer.lex(source).to_a
    passed = Gitskiff::TokenEnhancer.enhance(lexer.lex(source), lexer).to_a
    assert_equal original, passed
  end

  test 'enhancement preserves the token stream length and order' do
    source = 'gem "rails", "~> 8.1"'
    lexer = Rouge::Lexers::Ruby.new
    original = lexer.lex(source).to_a
    enhanced = Gitskiff::TokenEnhancer.enhance(lexer.lex(source), lexer).to_a
    assert_equal original.length, enhanced.length
    # Text content and token order are unchanged, only the token type moves.
    assert_equal original.map(&:last).join, enhanced.map(&:last).join
    assert_equal 'gem', enhanced.first[1]
    assert_equal Rouge::Token::Tokens::Name::Function, enhanced.first[0]
  end
end
